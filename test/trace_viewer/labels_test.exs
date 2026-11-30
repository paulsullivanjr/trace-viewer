defmodule TraceViewer.LabelsTest do
  use TraceViewer.DataCase, async: true

  import TraceViewer.Fixtures
  alias TraceViewer.{Labels, Traces}

  defp row(parser_kind, my_kind, parser_corr \\ false, my_corr \\ nil, id \\ 1) do
    %{
      event_id: id,
      text: "text #{id}",
      parser_kind: parser_kind,
      parser_correction: parser_corr,
      my_kind: my_kind,
      my_correction: my_corr
    }
  end

  describe "score/1, kind (positive = system)" do
    test "counts TP, FP, TN, FN and the rates" do
      rows =
        List.duplicate(row(:system, :system), 3) ++
          [row(:system, :human)] ++
          List.duplicate(row(:human, :human), 4) ++
          List.duplicate(row(:human, :system), 2)

      kind = Labels.score(rows).kind

      assert {kind.tp, kind.fp, kind.tn, kind.fn} == {3, 1, 4, 2}
      assert kind.tpr == 3 / 5
      assert kind.tnr == 4 / 5
      assert kind.labelled == 10
      assert kind.unlabelled == 0
    end

    test "rows without my label are skipped and counted" do
      kind = Labels.score([row(:system, :system), row(:human, nil)]).kind
      assert {kind.tp, kind.fp, kind.tn, kind.fn} == {1, 0, 0, 0}
      assert kind.labelled == 1
      assert kind.unlabelled == 1
    end

    test "a rate with nothing to divide by is nil" do
      kind = Labels.score([row(:system, :system)]).kind
      assert kind.tpr == 1.0
      assert kind.tnr == nil
    end

    test "lists every disagreement" do
      rows = [
        row(:system, :human, false, nil, 7),
        row(:human, :human, false, nil, 8),
        row(:human, :system, false, nil, 9)
      ]

      assert Enum.map(Labels.score(rows).kind.disagreements, & &1.event_id) == [7, 9]
    end
  end

  describe "score/1, correction (positive = correction)" do
    test "is scored separately, only over rows with my correction label" do
      rows = [
        row(:human, :human, true, true, 1),
        row(:human, :human, true, false, 2),
        row(:human, :human, false, false, 3),
        row(:human, :human, false, true, 4),
        row(:human, :human, false, nil, 5)
      ]

      corr = Labels.score(rows).correction
      assert {corr.tp, corr.fp, corr.tn, corr.fn} == {1, 1, 1, 1}
      assert {corr.tpr, corr.tnr} == {0.5, 0.5}
      assert {corr.labelled, corr.unlabelled} == {4, 1}
      assert Enum.map(corr.disagreements, & &1.event_id) == [2, 4]
    end
  end

  describe "CSV" do
    test "round trips commas, quotes, newlines and unicode" do
      rows = [["a", "b,c"], [~s(say "hi"), "line 1\nline 2"], ["é ✓", ""]]
      assert rows |> Labels.encode_csv() |> Labels.decode_csv() == rows
    end

    test "reads CRLF line endings, a BOM and a trailing newline (spreadsheet exports)" do
      assert Labels.decode_csv("﻿a,b\r\n1,\"x\r\ny\"\r\n") == [["a", "b"], ["1", "x\r\ny"]]
    end
  end

  describe "sample_csv/1 and parse_labels/1" do
    test "writes the columns with the last two empty, and reads them back" do
      csv =
        Labels.sample_csv([
          %{event_id: 5, text: "hi, there", parser_kind: :human, parser_correction: true}
        ])

      assert [header, data] = Labels.decode_csv(csv)
      assert header == ~w(event_id text parser_kind parser_correction my_kind my_correction)
      assert data == ["5", "hi, there", "human", "true", "", ""]

      assert {:ok,
              [
                %{
                  event_id: 5,
                  parser_kind: :human,
                  parser_correction: true,
                  my_kind: nil,
                  my_correction: nil
                }
              ]} =
               Labels.parse_labels(csv)
    end

    test "accepts short and mixed-case labels, and columns in any order" do
      csv =
        "my_correction,my_kind,event_id,parser_kind,parser_correction,text\nY,S,1,system,false,a\nno,Human,2,human,true,b\n0,user,3,human,false,c\n"

      assert {:ok, [a, b, c]} = Labels.parse_labels(csv)
      assert {a.my_kind, a.my_correction} == {:system, true}
      assert {b.my_kind, b.my_correction} == {:human, false}
      assert {c.my_kind, c.my_correction} == {:human, false}
    end

    test "a label it doesn't understand is an error naming the row" do
      csv =
        Labels.sample_csv([
          %{event_id: 5, text: "x", parser_kind: :human, parser_correction: false}
        ])

      csv = String.replace(csv, "false,,", "false,maybe,")

      assert {:error, message} = Labels.parse_labels(csv)
      assert message =~ "line 2"
      assert message =~ "event 5"
      assert message =~ ~s("maybe")
    end

    test "a missing column is an error" do
      assert {:error, message} = Labels.parse_labels("event_id,text\n1,a\n")
      assert message =~ "my_kind"
    end
  end

  describe "format_report/1" do
    test "prints both scores and the disagreements" do
      rows = [row(:system, :system, false, false, 1), row(:human, :system, false, nil, 2)]
      report = rows |> Labels.score() |> Labels.format_report()

      assert report =~ "Kind (positive = system): 2 labelled, 0 unlabelled"
      assert report =~ "TP 1  FP 0  TN 0  FN 1"
      assert report =~ "TPR 50.0%  TNR n/a"
      assert report =~ "event 2: parser human, you system: text 2"
      assert report =~ "Correction (positive = correction): 1 labelled, 1 unlabelled"
    end
  end

  describe "sample_events/1" do
    setup do
      trace = trace_fixture()

      events =
        for i <- 0..19 do
          kind = if rem(i, 2) == 0, do: :system, else: :user
          %{seq: i, kind: kind, content: "#{kind} #{i}", is_correction: i == 3}
        end

      # A subagent with a nested brief (a user event) that must never be sampled.
      events =
        events ++
          [%{seq: 20, kind: :subagent}, %{seq: 21, kind: :user, content: "brief", parent_seq: 20}]

      {:ok, _} = Traces.replace_events(trace, events)
      :ok
    end

    test "takes half system and half human, top level only" do
      sample = Labels.sample_events(n: 6, seed: 1)

      assert length(sample) == 6
      assert Enum.count(sample, &(&1.parser_kind == :system)) == 3
      assert Enum.count(sample, &(&1.parser_kind == :human)) == 3
      refute Enum.any?(sample, &(&1.text == "brief"))
    end

    test "the same seed gives the same sample, a different seed a different one" do
      ids = fn seed -> Enum.map(Labels.sample_events(n: 6, seed: seed), & &1.event_id) end
      assert ids.(1) == ids.(1)
      assert ids.(1) != ids.(2)
    end

    test "takes all of a kind when there are fewer than half" do
      sample = Labels.sample_events(n: 30, seed: 1)
      assert Enum.count(sample, &(&1.parser_kind == :system)) == 10
      assert Enum.count(sample, &(&1.parser_kind == :human)) == 10
    end

    test "carries the parser's correction flag and cuts text to 300 characters" do
      trace = trace_fixture()

      {:ok, _} =
        Traces.replace_events(trace, [%{seq: 0, kind: :user, content: String.duplicate("x", 400)}])

      sample = Labels.sample_events(n: 60, seed: 1)
      assert Enum.any?(sample, &(&1.parser_correction and &1.text == "user 3"))
      assert Enum.any?(sample, &(String.length(&1.text) == 300))
    end
  end
end
