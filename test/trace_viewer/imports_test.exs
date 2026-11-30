defmodule TraceViewer.ImportsTest do
  # Not async: the background import runs in another process and needs the shared sandbox.
  use TraceViewer.DataCase, async: false

  import TraceViewer.Fixtures
  import TraceViewer.ImportHelpers

  alias TraceViewer.{Imports, Reviews, Traces}

  @fixtures "test/fixtures/claude_code/projects"

  # A copy of the fixtures, so a test can change a session file.
  defp copy_fixtures do
    dir = Path.join(System.tmp_dir!(), "tv-imports-#{System.unique_integer([:positive])}")
    File.cp_r!(@fixtures, dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    dir
  end

  defp source_for(root), do: source_fixture(%{root_path: Path.expand(root)})

  describe "run/2" do
    test "the first import counts every session as new, the second as unchanged" do
      source = source_for(@fixtures)

      assert %{new: 7, changed: 0, unchanged: 0, skipped: 0, failed: 0, failures: []} =
               Imports.run(source)

      assert %{new: 0, changed: 0, unchanged: 7} = Imports.run(source)
      assert Repo.aggregate(Traces.Trace, :count) == 7
      assert Traces.get_source!(source.id).last_imported_at
    end

    test "a session that gained events counts as changed" do
      root = copy_fixtures()
      source = source_for(root)
      Imports.run(source)

      File.write!(
        Path.join(root, "-Users-me-projects-shop/plain-0001.jsonl"),
        ~s({"type": "user", "uuid": "u11", "sessionId": "plain-0001", "timestamp": "2026-11-28T14:05:00.000Z", "isSidechain": false, "message": {"role": "user", "content": "One more thing"}}\n),
        [:append]
      )

      assert %{new: 0, changed: 1, unchanged: 6} = Imports.run(source)
    end

    test "--project style filter limits the import" do
      assert %{new: 4} = Imports.run(source_for(@fixtures), project: "shop")
    end

    test "a session that fails is reported and the others still import" do
      dir = Path.join(System.tmp_dir!(), "tv-imports-#{System.unique_integer([:positive])}")
      File.mkdir_p!(Path.join(dir, "p"))
      on_exit(fn -> File.rm_rf!(dir) end)

      File.write!(
        Path.join(dir, "p/good.jsonl"),
        ~s({"type":"user","message":{"role":"user","content":"hi"}}\n)
      )

      bad = Path.join(dir, "p/bad.jsonl")
      File.write!(bad, "")
      File.chmod!(bad, 0o000)

      assert %{new: 1, failed: 1, failures: [{path, _message}]} = Imports.run(source_for(dir))
      assert path =~ "bad.jsonl"
    end

    test "broadcasts progress and then the result" do
      source = source_for(@fixtures)
      source_id = source.id
      Imports.subscribe()

      Imports.run(source)

      assert_received {:import_progress, ^source_id, %{done: 1, total: 7, new: 1}}
      assert_received {:import_progress, ^source_id, %{done: 7, total: 7}}
      assert_received {:import_finished, ^source_id, %{new: 7}}
    end

    test "re-importing keeps annotations and queue items" do
      source = source_for(@fixtures)
      Imports.run(source)

      trace = Repo.get_by!(Traces.Trace, external_id: "plain-0001")
      {:ok, _} = Reviews.save_annotation(trace, "me", %{verdict: :bad, note: "keep me"})
      {:ok, queue} = Reviews.create_queue(%{name: "q", source_id: source.id})
      Reviews.add_traces_to_queue(queue, [trace.id])

      Imports.run(source)

      assert %{verdict: :bad, note: "keep me"} = Reviews.get_annotation(trace.id, "me")
      assert [%{id: id}] = Reviews.list_queue_traces(queue)
      assert id == trace.id
    end
  end

  describe "start/1" do
    test "imports in the background and broadcasts when done" do
      source = source_for(@fixtures)
      source_id = source.id
      Imports.subscribe()

      assert :ok = Imports.start(source)
      assert %{new: 7} = wait_for_import(source_id)
    end

    test "only one import runs per source" do
      source = source_for(@fixtures)
      source_id = source.id
      Imports.subscribe()

      assert :ok = Imports.start(source)
      assert Imports.running?(source.id)
      assert {:error, :already_running} = Imports.start(source)

      wait_for_import(source_id)
      refute Imports.running?(source.id)
    end
  end

  describe "ensure_default_source/0" do
    test "creates the Claude Code source when there are none, and only then" do
      Imports.ensure_default_source()
      assert [source] = Traces.list_sources()
      assert source.kind == :claude_code
      assert source.root_path == Path.expand("~/.claude/projects")

      source_fixture(%{root_path: "/tmp/other"})
      Imports.ensure_default_source()
      assert length(Traces.list_sources()) == 2
    end
  end
end
