defmodule TraceViewer.Traces.EventTreeTest do
  use ExUnit.Case, async: true

  alias TraceViewer.Traces
  alias TraceViewer.Traces.Event

  defp ev(id, kind, fields \\ []), do: struct!(Event, [id: id, seq: id, kind: kind] ++ fields)

  defp shape(nodes) do
    for n <- nodes do
      {n.event.id, shape(n.children), n.report && n.report.id}
    end
  end

  test "flat events stay flat, in order" do
    events = [
      ev(1, :user),
      ev(2, :assistant),
      ev(3, :tool_call, call_id: "a"),
      ev(4, :tool_result, call_id: "a")
    ]

    assert shape(Traces.event_tree(events)) == [
             {1, [], nil},
             {2, [], nil},
             {3, [], nil},
             {4, [], nil}
           ]
  end

  test "a subagent holds its own steps, and its report moves inside" do
    events = [
      ev(1, :user),
      ev(2, :subagent, call_id: "s", content: "Write the tests"),
      ev(3, :user, parent_event_id: 2, content: "Write the tests"),
      ev(4, :tool_call, parent_event_id: 2, call_id: "x"),
      ev(5, :tool_result, parent_event_id: 2, call_id: "x", is_error: true),
      ev(6, :assistant, parent_event_id: 2),
      ev(7, :tool_result, call_id: "s"),
      ev(8, :assistant)
    ]

    # The child repeating the brief is dropped: the block header shows it.
    assert shape(Traces.event_tree(events)) == [
             {1, [], nil},
             {2, [{4, [], nil}, {5, [], nil}, {6, [], nil}], 7},
             {8, [], nil}
           ]
  end

  test "the brief child is kept when it isn't the brief (whitespace aside)" do
    events = [
      ev(1, :subagent, call_id: "s", content: "Do  the\nthing"),
      ev(2, :user, parent_event_id: 1, content: "Do the thing"),
      ev(3, :subagent, call_id: "t", content: "Other"),
      ev(4, :user, parent_event_id: 3, content: "Something else")
    ]

    assert shape(Traces.event_tree(events)) == [{1, [], nil}, {3, [{4, [], nil}], nil}]
  end

  test "nested subagents nest, each with its own report" do
    events = [
      ev(1, :subagent, call_id: "outer"),
      ev(2, :subagent, parent_event_id: 1, call_id: "inner"),
      ev(3, :assistant, parent_event_id: 2),
      ev(4, :tool_result, parent_event_id: 1, call_id: "inner"),
      ev(5, :tool_result, call_id: "outer")
    ]

    assert shape(Traces.event_tree(events)) == [{1, [{2, [{3, [], nil}], 4}], 5}]
  end

  test "an unmatched subagent (no call id) has no report" do
    events = [
      ev(1, :tool_result, call_id: nil),
      ev(2, :subagent, name: "unmatched", content: "brief"),
      ev(3, :assistant, parent_event_id: 2)
    ]

    assert shape(Traces.event_tree(events)) == [{1, [], nil}, {2, [{3, [], nil}], nil}]
  end
end
