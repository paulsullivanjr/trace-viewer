defmodule TraceViewer.ExportsTest do
  use TraceViewer.DataCase, async: true

  import TraceViewer.Fixtures
  alias TraceViewer.{Exports, Reviews, Traces}
  alias TraceViewer.Traces.Filters

  @bom "﻿"
  @tricky_note "Said \"done\", but tests fail,\nand it never re-ran them"

  describe "csv/2" do
    test "starts with a BOM, quotes every field, doubles quotes, keeps line breaks in a cell" do
      csv = Exports.csv(["a", "b"], [["x,y", "say \"hi\"\nbye"], [nil, 3]])

      assert csv ==
               @bom <>
                 "\"a\",\"b\"\r\n" <> "\"x,y\",\"say \"\"hi\"\"\nbye\"\r\n" <> "\"\",\"3\"\r\n"
    end

    test "round-trips through a standard parser: one row per record, one cell per field" do
      csv = Exports.csv(["note"], [[@tricky_note], ["ünïcode ✓"]])
      assert String.starts_with?(csv, @bom)
      assert parse_csv(csv) == [["note"], [@tricky_note], ["ünïcode ✓"]]
    end
  end

  describe "annotations" do
    setup do
      source = source_fixture(%{name: "Claude Code"})

      trace =
        trace_fixture(source, %{
          title: "Add a flags table, with per-env state",
          project: "flag-service",
          started_at: ~U[2026-11-28 14:02:00Z],
          outcome: "unknown",
          flags: [:correction, :tool_error]
        })

      {:ok, 6} =
        Traces.replace_events(trace, [
          %{seq: 0, kind: :user, content: "Add a flags table, with per-env state"},
          %{seq: 1, kind: :assistant, content: "I'll create the migration first."},
          %{seq: 2, kind: :tool_call, name: "Bash", content: "{}"},
          %{seq: 3, kind: :assistant, content: "Done: all tests pass.\nNothing else to do."},
          %{seq: 4, kind: :subagent, name: "tests", content: "run tests"},
          %{seq: 5, kind: :assistant, parent_seq: 4, content: "subagent report"}
        ])

      pinned = Enum.find(Traces.list_events(trace), &(&1.seq == 3))

      {:ok, slow} = Reviews.create_failure_mode(%{name: "false success"})
      {:ok, extra} = Reviews.create_failure_mode(%{name: "did extra work"})
      {:ok, old} = Reviews.create_failure_mode(%{name: "old name"})

      {:ok, ann} =
        Reviews.save_annotation(trace, "ana", %{
          verdict: :bad,
          note: @tricky_note,
          ideal_output: "Run mix test, then report the failure",
          whose: :claude_work,
          first_problem_event_id: pinned.id
        })

      {:ok, _} = Reviews.set_failure_modes(ann, [slow.id, extra.id, old.id])
      old |> Ecto.Changeset.change(merged_into_id: slow.id) |> Repo.update!()

      {:ok, q1} = Reviews.create_queue(%{name: "Flag svc, wk 48"})
      {:ok, q2} = Reviews.create_queue(%{name: "Regressions"})
      {:ok, 1} = Reviews.add_traces_to_queue(q1, [trace.id])
      {:ok, 1} = Reviews.add_traces_to_queue(q2, [trace.id])

      skipped = trace_fixture(source, %{title: "Skipped one", project: "shop"})
      {:ok, _} = Reviews.save_annotation(skipped, "ana", %{verdict: :skip})
      _unrated = trace_fixture(source, %{title: "Not rated", project: "shop"})

      %{source: source, trace: trace, skipped: skipped, q1: q1}
    end

    test "one record per annotated trace, every column filled", %{trace: trace} do
      records = Exports.annotation_records(%Filters{project: "flag-service"}, "ana")

      assert [record] = records

      assert Map.take(record, Exports.annotation_columns()) == %{
               trace_id: trace.id,
               input: "Add a flags table, with per-env state",
               context: "Claude Code · flag-service",
               output: "Done: all tests pass.\nNothing else to do.",
               pass_fail: "fail",
               open_code: @tricky_note,
               axial_code: ["did extra work", "false success"],
               ideal_output: "Run mix test, then report the failure",
               judge_label: nil,
               judge_critique: nil,
               whose: "claude_work",
               first_problem: "step 4: Done: all tests pass.",
               flags: ["correction", "tool_error"],
               outcome: "unknown",
               queues: ["Flag svc, wk 48", "Regressions"]
             }
    end

    test "unannotated traces are left out; skip exports as skip", %{source: source} do
      records = Exports.annotation_records(%Filters{source: source.id}, "ana")
      assert records |> Enum.map(& &1.pass_fail) |> Enum.sort() == ["fail", "skip"]
    end

    test "respects the filters and the reviewer", %{source: source, q1: q1, trace: trace} do
      assert [%{trace_id: id}] = Exports.annotation_records(%Filters{queue: q1.id}, "ana")
      assert id == trace.id
      assert [%{pass_fail: "skip"}] = Exports.annotation_records(%Filters{status: :skip}, "ana")
      assert Exports.annotation_records(%Filters{source: source.id}, "ben") == []
    end

    test "the CSV has the columns in order and keeps tricky notes in one cell", %{source: source} do
      csv = Exports.annotations_csv(%Filters{source: source.id, project: "flag-service"}, "ana")
      assert String.starts_with?(csv, @bom)

      assert [header, row] = parse_csv(csv)

      assert header ==
               ~w(trace_id input context output pass_fail open_code axial_code ideal_output
                  judge_label judge_critique whose first_problem flags outcome queues)

      cells = Enum.zip(header, row) |> Map.new()
      assert cells["input"] == "Add a flags table, with per-env state"
      assert cells["open_code"] == @tricky_note
      assert cells["axial_code"] == "did extra work; false success"
      assert cells["queues"] == "Flag svc, wk 48; Regressions"
      assert cells["judge_label"] == ""
    end
  end

  describe "eval runs" do
    test "context has condition and repeat; output has the final message and checks" do
      source = source_fixture(%{kind: :eval_runs, name: "Eval runs", root_path: "/evals"})

      trace =
        trace_fixture(source, %{
          title: "Add a counter LiveView",
          project: "Add a counter LiveView",
          outcome: "checks_fail",
          metadata: %{
            "condition" => "with skill",
            "repeat" => 2,
            "final" => String.duplicate("a", 600),
            "checks" => %{"mix_test" => "pass", "credo" => "fail"}
          }
        })

      {:ok, _} = Reviews.save_annotation(trace, "ana", %{verdict: :good})

      assert [record] = Exports.annotation_records(%Filters{source: source.id}, "ana")

      assert record.context ==
               "Eval runs · Add a counter LiveView · condition: with skill · repeat 2"

      assert record.output == String.duplicate("a", 500) <> " · checks: credo=fail, mix_test=pass"
      assert record.pass_fail == "pass"
      assert record.first_problem == nil
    end
  end

  describe "failure_modes_csv/2" do
    test "counts modes on fail traces only, with share of fails and a no-mode row" do
      source = source_fixture()
      {:ok, slow} = Reviews.create_failure_mode(%{name: "slow, really"})
      {:ok, wrong} = Reviews.create_failure_mode(%{name: "wrong"})

      tag = fn verdict, modes ->
        {:ok, ann} = Reviews.save_annotation(trace_fixture(source), "ana", %{verdict: verdict})
        {:ok, _} = Reviews.set_failure_modes(ann, Enum.map(modes, & &1.id))
      end

      tag.(:bad, [slow, wrong])
      tag.(:bad, [slow])
      tag.(:bad, [])
      tag.(:bad, [])
      tag.(:good, [wrong])

      csv = Exports.failure_modes_csv(%Filters{source: source.id}, "ana")

      assert parse_csv(csv) == [
               ["axial_code", "count", "share_of_fails"],
               ["slow, really", "2", "0.5"],
               ["wrong", "1", "0.25"],
               ["(no mode)", "2", "0.5"]
             ]
    end
  end

  describe "traces_jsonl/3" do
    setup do
      source = source_fixture(%{name: "Claude Code"})
      rated = trace_fixture(source, %{title: "Rated, \"quoted\"", project: "p"})
      unrated = trace_fixture(source, %{title: "Not rated", project: "p"})
      _other = trace_fixture(source, %{title: "Other project", project: "q"})

      {:ok, 2} =
        Traces.replace_events(rated, [
          %{seq: 0, kind: :user, content: "Rated, \"quoted\""},
          %{seq: 1, kind: :assistant, content: "line one\nline two"}
        ])

      {:ok, _} = Reviews.save_annotation(rated, "ana", %{verdict: :bad, note: "a, b\nc"})
      %{source: source, rated: rated, unrated: unrated}
    end

    test "one JSON object per line, unannotated traces included, filters respected",
         %{source: source, rated: rated, unrated: unrated} do
      jsonl = Exports.traces_jsonl(%Filters{source: source.id, project: "p"}, "ana")
      lines = jsonl |> String.split("\n", trim: true) |> Enum.map(&Jason.decode!/1)

      assert lines |> Enum.map(& &1["trace_id"]) |> Enum.sort() ==
               Enum.sort([rated.id, unrated.id])

      line = Enum.find(lines, &(&1["trace_id"] == rated.id))
      assert line["input"] == "Rated, \"quoted\""
      assert line["output"] == "line one\nline two"
      assert line["open_code"] == "a, b\nc"
      assert line["pass_fail"] == "fail"
      assert line["axial_code"] == []
      assert line["source"] == "Claude Code"
      assert line["project"] == "p"
      refute Map.has_key?(line, "messages")

      assert Enum.find(lines, &(&1["trace_id"] == unrated.id))["pass_fail"] == nil
    end

    test "messages: true adds each trace's events", %{source: source, rated: rated} do
      jsonl = Exports.traces_jsonl(%Filters{source: source.id, q: nil}, "ana", messages: true)
      lines = jsonl |> String.split("\n", trim: true) |> Enum.map(&Jason.decode!/1)
      line = Enum.find(lines, &(&1["trace_id"] == rated.id))

      assert [
               %{"seq" => 0, "kind" => "user", "content" => "Rated, \"quoted\""},
               %{"seq" => 1, "kind" => "assistant", "content" => "line one\nline two"}
             ] = line["messages"]
    end
  end

  # A small RFC 4180 reader for the tests: strips the BOM, handles quoted cells with
  # commas, doubled quotes and line breaks.
  defp parse_csv(@bom <> csv), do: parse_csv(csv, [], [], "", false)

  defp parse_csv("", rows, row, "", false) when row == [], do: Enum.reverse(rows)

  defp parse_csv("\"\"" <> rest, rows, row, cell, true),
    do: parse_csv(rest, rows, row, cell <> "\"", true)

  defp parse_csv("\"" <> rest, rows, row, cell, quoted?),
    do: parse_csv(rest, rows, row, cell, !quoted?)

  defp parse_csv("," <> rest, rows, row, cell, false),
    do: parse_csv(rest, rows, [cell | row], "", false)

  defp parse_csv("\r\n" <> rest, rows, row, cell, false),
    do: parse_csv(rest, [Enum.reverse([cell | row]) | rows], [], "", false)

  defp parse_csv(<<c::utf8, rest::binary>>, rows, row, cell, quoted?),
    do: parse_csv(rest, rows, row, cell <> <<c::utf8>>, quoted?)
end
