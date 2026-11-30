defmodule TraceViewer.SourcesConfigTest do
  # Not async: it changes the :sources application env.
  use TraceViewer.DataCase, async: false

  import TraceViewer.Fixtures
  alias TraceViewer.{Imports, Traces}

  setup do
    previous = Application.get_env(:trace_viewer, :sources)
    on_exit(fn -> Application.put_env(:trace_viewer, :sources, previous) end)
  end

  defp configure(sources), do: Application.put_env(:trace_viewer, :sources, sources)

  test "list_sources/0 shows only enabled kinds" do
    configure(claude_code: [enabled: false], eval_runs: [enabled: true])
    source_fixture(%{kind: :claude_code})
    runs = source_fixture(%{kind: :eval_runs, name: "Eval runs"})

    assert Traces.list_sources() == [runs]
  end

  test "nothing is enabled without config" do
    configure([])
    source_fixture()
    assert Traces.list_sources() == []
  end

  test "configured_root/1 is the root of an enabled kind, else nil" do
    configure(
      claude_code: [enabled: true, root: "/data/cc"],
      eval_runs: [enabled: false, root: "/x"]
    )

    assert Traces.configured_root(:claude_code) == "/data/cc"
    assert Traces.configured_root(:eval_runs) == nil
    assert Traces.enabled?(:claude_code)
    refute Traces.enabled?(:eval_runs)
  end

  test "ensure_configured_sources/0 adds one source per enabled kind with a root, once" do
    configure(
      claude_code: [enabled: true, root: "/data/cc"],
      eval_runs: [enabled: true, root: "/data/runs"],
      harness: [enabled: false, root: "/data/h"]
    )

    Imports.ensure_configured_sources()
    Imports.ensure_configured_sources()

    assert [
             %{kind: :claude_code, name: "Claude Code", root_path: "/data/cc"},
             %{kind: :eval_runs, name: "Eval runs", root_path: "/data/runs"}
           ] =
             Traces.list_sources()
  end

  test "an enabled kind with no root adds no source" do
    configure(eval_runs: [enabled: true])
    Imports.ensure_configured_sources()
    assert Traces.list_sources() == []
  end
end
