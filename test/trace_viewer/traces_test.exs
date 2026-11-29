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

    test "an invalid event rolls back the whole replace" do
      trace = trace_fixture()
      {:ok, _} = Traces.replace_events(trace, [%{seq: 0, kind: :user}])

      assert {:error, _} = Traces.replace_events(trace, [%{seq: 0, kind: :not_a_kind}])
      assert [%{kind: :user}] = Traces.list_events(trace)
    end
  end
end
