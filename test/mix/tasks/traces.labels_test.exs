defmodule Mix.Tasks.Traces.LabelsTest do
  # Not async: it swaps the global Mix shell.
  use TraceViewer.DataCase, async: false

  import TraceViewer.Fixtures
  alias TraceViewer.{Labels, Traces}

  setup do
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)

    dir = Path.join(System.tmp_dir!(), "tv-labels-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)

    events =
      for i <- 0..9, do: %{seq: i, kind: Enum.at([:system, :user], rem(i, 2)), content: "m#{i}"}

    {:ok, _} = Traces.replace_events(trace_fixture(), events)

    %{path: Path.join(dir, "label_sample.csv")}
  end

  describe "mix traces.label_sample" do
    test "writes the sample CSV", %{path: path} do
      Mix.Tasks.Traces.LabelSample.run(["--out", path, "--n", "4"])

      assert_received {:mix_shell, :info, ["Wrote 4 events (2 system, 2 human) to " <> _]}
      assert {:ok, rows} = path |> File.read!() |> Labels.parse_labels()
      assert length(rows) == 4
      assert Enum.all?(rows, &(is_nil(&1.my_kind) and is_nil(&1.my_correction)))
    end

    test "won't overwrite an existing file without --force", %{path: path} do
      File.write!(path, "my labels")

      assert_raise Mix.Error, ~r/already exists/, fn ->
        Mix.Tasks.Traces.LabelSample.run(["--out", path])
      end

      assert File.read!(path) == "my labels"

      Mix.Tasks.Traces.LabelSample.run(["--out", path, "--force"])
      assert File.read!(path) =~ "event_id,text"
    end

    test "says when a kind has fewer events than asked for", %{path: path} do
      Mix.Tasks.Traces.LabelSample.run(["--out", path])
      assert_received {:mix_shell, :info, ["Wrote 10 events (5 system, 5 human) to " <> _]}

      assert_received {:mix_shell, :info,
                       ["Only 5 system and 5 human events were available" <> _]}
    end
  end

  describe "mix traces.score_labels" do
    test "prints the scores for a labelled file", %{path: path} do
      File.write!(path, """
      event_id,text,parser_kind,parser_correction,my_kind,my_correction
      1,hello,human,false,human,no
      2,<system-reminder>,system,false,human,
      """)

      Mix.Tasks.Traces.ScoreLabels.run([path])

      assert_received {:mix_shell, :info, [report]}
      assert report =~ "TP 0  FP 1  TN 1  FN 0"
      assert report =~ "event 2: parser system, you human"
    end

    test "a bad label stops with the row named", %{path: path} do
      File.write!(
        path,
        "event_id,text,parser_kind,parser_correction,my_kind,my_correction\n1,a,human,false,maybe,\n"
      )

      assert_raise Mix.Error, ~r/line 2/, fn -> Mix.Tasks.Traces.ScoreLabels.run([path]) end
    end

    test "needs a file" do
      assert_raise Mix.Error, ~r/Usage/, fn -> Mix.Tasks.Traces.ScoreLabels.run([]) end
    end
  end
end
