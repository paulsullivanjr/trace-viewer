defmodule TraceViewer.TracesTest do
  use TraceViewer.DataCase, async: true

  import TraceViewer.Fixtures
  alias TraceViewer.Traces

  describe "sources" do
    test "create_source/1 with valid attrs" do
      assert {:ok, source} =
               Traces.create_source(%{kind: :claude_code, name: "CC", root_path: "/x"})

      assert source.kind == :claude_code
      assert Traces.get_source!(source.id).name == "CC"
      assert [%{id: id}] = Traces.list_sources()
      assert id == source.id
    end

    test "create_source/1 requires kind, name and root path" do
      assert {:error, changeset} = Traces.create_source(%{})
      assert %{kind: _, name: _, root_path: _} = errors_on(changeset)
    end

    test "create_source/1 rejects an unknown kind" do
      assert {:error, changeset} =
               Traces.create_source(%{kind: "nope", name: "x", root_path: "/x"})

      assert %{kind: _} = errors_on(changeset)
    end
  end

  describe "upsert_trace/2" do
    test "inserts a new trace under the source" do
      source = source_fixture()

      assert {:ok, trace} =
               Traces.upsert_trace(source, %{
                 external_id: "abc",
                 title: "Add flags table",
                 flags: [:correction, :tool_error],
                 cost_usd: "0.42"
               })

      assert trace.source_id == source.id
      assert trace.flags == [:correction, :tool_error]
      assert Decimal.equal?(trace.cost_usd, Decimal.new("0.42"))
    end

    test "re-importing the same external id updates in place, keeping the id" do
      source = source_fixture()
      {:ok, first} = Traces.upsert_trace(source, %{external_id: "abc", title: "old"})
      {:ok, second} = Traces.upsert_trace(source, %{external_id: "abc", title: "new"})

      assert second.id == first.id
      assert Traces.get_trace!(first.id).title == "new"
      assert Repo.aggregate(Traces.Trace, :count) == 1
    end

    test "the same external id in two sources gives two traces" do
      {:ok, a} = Traces.upsert_trace(source_fixture(), %{external_id: "abc"})
      {:ok, b} = Traces.upsert_trace(source_fixture(), %{external_id: "abc"})
      assert a.id != b.id
    end

    test "stores token totals in the billions (cache reads add up)" do
      attrs = %{external_id: "big", input_tokens: 6_144_631_000, duration_ms: 3_000_000_000}
      assert {:ok, trace} = Traces.upsert_trace(source_fixture(), attrs)
      assert Traces.get_trace!(trace.id).input_tokens == 6_144_631_000
    end

    test "rejects an unknown flag" do
      assert {:error, changeset} =
               Traces.upsert_trace(source_fixture(), %{external_id: "x", flags: [:bogus]})

      assert %{flags: _} = errors_on(changeset)
    end
  end

  describe "replace_events/2" do
    test "stores events in seq order and sets event_count" do
      trace = trace_fixture()

      assert {:ok, 3} =
               Traces.replace_events(trace, [
                 %{seq: 2, kind: :tool_result, content: "ok"},
                 %{seq: 1, kind: :tool_call, name: "Bash", call_id: "c1"},
                 %{seq: 0, kind: :user, content: "hi"}
               ])

      assert Enum.map(Traces.list_events(trace), & &1.seq) == [0, 1, 2]
      assert Traces.get_trace!(trace.id).event_count == 3
    end

    test "nests subagent events under their parent via parent_seq" do
      trace = trace_fixture()

      {:ok, _} =
        Traces.replace_events(trace, [
          %{seq: 0, kind: :subagent, name: "tests"},
          %{seq: 1, kind: :tool_call, name: "Bash", parent_seq: 0}
        ])

      [parent, child] = Traces.list_events(trace)
      assert child.parent_event_id == parent.id
      assert parent.parent_event_id == nil
    end

    test "replacing removes the old events" do
      trace = trace_fixture()
      {:ok, _} = Traces.replace_events(trace, [%{seq: 0, kind: :user}, %{seq: 1, kind: :user}])
      {:ok, 1} = Traces.replace_events(trace, [%{seq: 0, kind: :assistant}])

      assert [%{kind: :assistant}] = Traces.list_events(trace)
      assert Traces.get_trace!(trace.id).event_count == 1
    end

    test "keeps a pinned first problem on the event with the same seq" do
      trace = trace_fixture()

      {:ok, _} =
        Traces.replace_events(trace, [%{seq: 0, kind: :user}, %{seq: 1, kind: :assistant}])

      [_, pinned] = Traces.list_events(trace)
      {:ok, _} = TraceViewer.Reviews.toggle_first_problem(trace, "me", pinned.id)

      # The session grew by one event (as when it's resumed) and is re-imported.
      {:ok, 3} =
        Traces.replace_events(trace, [
          %{seq: 0, kind: :user},
          %{seq: 1, kind: :assistant},
          %{seq: 2, kind: :user}
        ])

      [_, new_pinned, _] = Traces.list_events(trace)

      assert TraceViewer.Reviews.get_annotation(trace.id, "me").first_problem_event_id ==
               new_pinned.id
    end

    test "an invalid event rolls back the whole replace" do
      trace = trace_fixture()
      {:ok, _} = Traces.replace_events(trace, [%{seq: 0, kind: :user}])

      assert {:error, _} = Traces.replace_events(trace, [%{seq: 0, kind: :not_a_kind}])
      assert [%{kind: :user}] = Traces.list_events(trace)
    end
  end

  describe "save_trace/3" do
    test "upserts the trace and replaces its events together" do
      source = source_fixture()
      events = [%{seq: 0, kind: :user, content: "hi"}, %{seq: 1, kind: :assistant}]

      assert {:ok, trace} = Traces.save_trace(source, %{external_id: "s1"}, events)
      assert trace.event_count == 2
      assert {:ok, again} = Traces.save_trace(source, %{external_id: "s1"}, tl(events))
      assert again.id == trace.id
      assert again.event_count == 1
    end

    test "a bad event leaves the earlier import untouched" do
      source = source_fixture()

      {:ok, trace} =
        Traces.save_trace(source, %{external_id: "s1", title: "old"}, [%{seq: 0, kind: :user}])

      assert {:error, _} =
               Traces.save_trace(source, %{external_id: "s1", title: "new"}, [
                 %{seq: 0, kind: :bogus}
               ])

      assert Traces.get_trace!(trace.id).title == "old"
      assert Traces.get_trace!(trace.id).event_count == 1
    end
  end

  describe "get_or_create_source/1 and mark_imported/1" do
    test "returns the same source for the same kind and root" do
      attrs = %{kind: :claude_code, name: "Claude Code", root_path: "/x"}
      {:ok, a} = Traces.get_or_create_source(attrs)
      {:ok, b} = Traces.get_or_create_source(attrs)
      assert a.id == b.id

      {:ok, c} = Traces.get_or_create_source(%{attrs | root_path: "/y"})
      assert c.id != a.id
    end

    test "mark_imported/1 sets last_imported_at" do
      {:ok, source} = Traces.mark_imported(source_fixture())
      assert %DateTime{} = source.last_imported_at
    end
  end
end
