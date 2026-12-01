defmodule TraceViewer.Importers.ClaudeCodeTest do
  use TraceViewer.DataCase, async: true

  import TraceViewer.Fixtures
  alias TraceViewer.Importers.ClaudeCode
  alias TraceViewer.{Reviews, Traces}

  @root "test/fixtures/claude_code/projects"

  defp item(id), do: Enum.find(ClaudeCode.discover(root: @root), &(&1.external_id == id))

  describe "discover/1" do
    test "finds main sessions, not subagent files" do
      ids = ClaudeCode.discover(root: @root) |> Enum.map(& &1.external_id) |> Enum.sort()

      assert ids == ~w(agentfile-0006 correction-0003 injected-0002 nested-0005
                       plain-0001 sidechain-0007 tool-errors-0004)
    end

    test "collects each session's subagent files from both layouts" do
      assert item("nested-0005").subagent_paths |> Enum.map(&Path.basename/1) ==
               ["agent-aaa111.jsonl", "agent-ccc333.jsonl"]

      assert item("agentfile-0006").subagent_paths |> Enum.map(&Path.basename/1) ==
               ["agent-bbb222.jsonl"]

      assert item("plain-0001").subagent_paths == []
      assert item("plain-0001").project_folder == "-Users-me-projects-shop"
    end

    test "filters by project folder substring" do
      ids =
        ClaudeCode.discover(root: @root, project: "flag-service") |> Enum.map(& &1.external_id)

      assert Enum.sort(ids) == ~w(agentfile-0006 nested-0005 sidechain-0007)
    end

    test "a missing root finds nothing" do
      assert ClaudeCode.discover(root: "test/fixtures/does-not-exist") == []
    end
  end

  describe "import/2" do
    test "saves the trace and its nested events" do
      source = source_fixture(%{root_path: @root})

      assert {:ok, trace} = ClaudeCode.import(source, item("nested-0005"))
      assert trace.external_id == "nested-0005"
      assert trace.project == "flag-service"
      assert trace.source_id == source.id

      events = Traces.list_events(trace)
      assert Traces.get_trace!(trace.id).event_count == length(events)
      [subagent | _] = Enum.filter(events, &(&1.kind == :subagent))
      assert Enum.count(events, &(&1.parent_event_id == subagent.id)) == 6
    end

    test "re-importing updates in place and keeps annotations and queues" do
      source = source_fixture(%{root_path: @root})
      {:ok, trace} = ClaudeCode.import(source, item("plain-0001"))
      {:ok, _} = Reviews.save_annotation(trace, "paul", %{verdict: :bad, note: "keep me"})
      {:ok, queue} = Reviews.create_queue(%{name: "Q"})
      {:ok, 1} = Reviews.add_traces_to_queue(queue, [trace.id])

      assert {:ok, again} = ClaudeCode.import(source, item("plain-0001"))

      assert again.id == trace.id
      assert length(Traces.list_events(again)) == 7
      assert Reviews.get_annotation(trace.id, "paul").note == "keep me"
      assert [%{id: id}] = Reviews.list_queue_traces(queue)
      assert id == trace.id
    end

    test "falls back to the folder name when no event has a cwd" do
      dir = Path.join(System.tmp_dir!(), "tv-import-#{System.unique_integer([:positive])}")
      File.mkdir_p!(Path.join(dir, "-Users-me-projects-nocwd"))
      on_exit(fn -> File.rm_rf!(dir) end)

      File.write!(
        Path.join(dir, "-Users-me-projects-nocwd/s1.jsonl"),
        ~s({"type":"user","message":{"role":"user","content":"hello"}}\n)
      )

      [item] = ClaudeCode.discover(root: dir)
      {:ok, trace} = ClaudeCode.import(source_fixture(), item)
      assert trace.project == "-Users-me-projects-nocwd"
    end

    test "skips a session with no messages" do
      dir = Path.join(System.tmp_dir!(), "tv-import-#{System.unique_integer([:positive])}")
      File.mkdir_p!(Path.join(dir, "p"))
      on_exit(fn -> File.rm_rf!(dir) end)
      File.write!(Path.join(dir, "p/empty.jsonl"), ~s({"type":"permission-mode"}\n))

      [item] = ClaudeCode.discover(root: dir)
      assert ClaudeCode.import(source_fixture(), item) == {:skip, :no_messages}
    end
  end

  describe "metadata_card/1" do
    test "lists what matters for a Claude Code session" do
      {:ok, trace} = ClaudeCode.import(source_fixture(), item("nested-0005"))
      card = Map.new(ClaudeCode.metadata_card(trace))

      assert card["Project"] == "flag-service"
      assert card["Git branch"] == "flags-table"
      assert card["Model"] == "claude-opus-5-5"
      assert card["Corrections"] == "0"
      assert card["Tool errors"] == "0 · 1 in subagents"
      assert card["Files edited"] == "test/flag_state_test.exs"
      assert card["Subagents used"] == "tests"
      assert card["Duration"] =~ "s"
      assert card["Tokens"] =~ " in / "
    end
  end
end
