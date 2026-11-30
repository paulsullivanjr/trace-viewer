defmodule Mix.Tasks.Traces.ImportTest do
  # Not async: it swaps the global Mix shell.
  use TraceViewer.DataCase, async: false

  alias TraceViewer.Traces

  @root "test/fixtures/claude_code/projects"

  setup do
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)
  end

  test "imports every session under the root, and re-running changes nothing" do
    Mix.Tasks.Traces.Import.run(["--source", "claude_code", "--root", @root])

    assert_received {:mix_shell, :info,
                     ["Imported 7 (7 new, 0 changed, 0 unchanged), skipped 0, failed 0" <> _]}

    [source] = Traces.list_sources()
    assert source.kind == :claude_code
    assert source.root_path == Path.expand(@root)
    assert source.last_imported_at
    assert Repo.aggregate(Traces.Trace, :count) == 7

    Mix.Tasks.Traces.Import.run(["--root", @root])
    assert_received {:mix_shell, :info, ["Imported 7 (0 new, 0 changed, 7 unchanged)" <> _]}
    assert length(Traces.list_sources()) == 1
    assert Repo.aggregate(Traces.Trace, :count) == 7
  end

  test "--project limits the import" do
    Mix.Tasks.Traces.Import.run(["--root", @root, "--project", "shop"])
    assert_received {:mix_shell, :info, ["Imported 4 (4 new" <> _]}
  end

  test "a session that fails is reported and the others still import" do
    dir = Path.join(System.tmp_dir!(), "tv-task-#{System.unique_integer([:positive])}")
    File.mkdir_p!(Path.join(dir, "p"))
    on_exit(fn -> File.rm_rf!(dir) end)

    File.write!(
      Path.join(dir, "p/good.jsonl"),
      ~s({"type":"user","message":{"role":"user","content":"hi"}}\n)
    )

    bad = Path.join(dir, "p/bad.jsonl")
    File.write!(bad, "")
    File.chmod!(bad, 0o000)

    Mix.Tasks.Traces.Import.run(["--root", dir])

    assert_received {:mix_shell, :info,
                     ["Imported 1 (1 new, 0 changed, 0 unchanged), skipped 0, failed 1" <> _]}

    assert_received {:mix_shell, :error, ["  " <> message]}
    assert message =~ "bad.jsonl"
  end

  test "rejects an unknown source" do
    assert_raise Mix.Error, ~r/Unknown source/, fn ->
      Mix.Tasks.Traces.Import.run(["--source", "nope", "--root", @root])
    end
  end

  test "imports eval runs" do
    Mix.Tasks.Traces.Import.run(["--source", "eval_runs", "--root", "test/fixtures/eval_runs"])

    assert_received {:mix_shell, :info,
                     ["Imported 4 (4 new, 0 changed, 0 unchanged), skipped 1, failed 0" <> _]}

    assert [%{kind: :eval_runs, name: "Eval runs"}] = Traces.list_sources()
  end

  test "with no --root and no configured root, it asks for one" do
    assert_raise Mix.Error, ~r/No root folder/, fn ->
      Mix.Tasks.Traces.Import.run(["--source", "eval_runs"])
    end
  end
end
