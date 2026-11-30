defmodule TraceViewerWeb.QueueReviewLiveTest do
  use TraceViewerWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import TraceViewer.Fixtures
  alias TraceViewer.{Reviews, Traces}

  setup %{conn: conn} do
    source = source_fixture()
    {:ok, queue} = Reviews.create_queue(%{name: "Week 48"})
    %{conn: init_test_session(conn, %{"reviewer" => "ana"}), source: source, queue: queue}
  end

  defp session(source, title, events, attrs \\ %{}) do
    attrs =
      Map.merge(
        %{
          external_id: "s-#{System.unique_integer([:positive])}",
          title: title,
          project: "flag-service",
          metadata: %{"git_branch" => "flags-table"}
        },
        attrs
      )

    {:ok, trace} = Traces.save_trace(source, attrs, events)
    trace
  end

  defp e(seq, kind, fields),
    do: Map.merge(%{seq: seq, kind: kind, timestamp: ~U[2026-11-28 14:02:00Z]}, Map.new(fields))

  defp event_id(trace, seq), do: Enum.find(Traces.list_events(trace), &(&1.seq == seq)).id

  defp add(queue, traces),
    do: {:ok, _} = Reviews.add_traces_to_queue(queue, Enum.map(traces, & &1.id))

  test "opens the queue's first trace, with the queue down the left", %{
    conn: conn,
    source: s,
    queue: q
  } do
    a = session(s, "Add flags table", [e(0, :user, content: "add a flags table")])
    b = session(s, "Fix LiveView test", [])
    add(q, [a, b])
    {:ok, _} = Reviews.save_annotation(b, "ana", %{verdict: :bad})

    {:ok, view, _html} = live(conn, ~p"/queues/#{q.id}")

    assert has_element?(view, "#queue-name", "Week 48")
    assert has_element?(view, "#queue-count", "2")
    assert has_element?(view, "#queue-trace-#{a.id}[aria-current]")
    refute has_element?(view, "#queue-trace-#{b.id}[aria-current]")
    assert has_element?(view, "#queue-trace-#{b.id} [data-status='bad']")
    assert has_element?(view, "#trace-title", "Add flags table")
  end

  test "?trace= switches trace; clicking one patches the URL; unknown falls back to the first",
       %{conn: conn, source: s, queue: q} do
    a = session(s, "First", [])
    b = session(s, "Second", [])
    other = session(s, "Not in the queue", [])
    add(q, [a, b])

    {:ok, view, _html} = live(conn, ~p"/queues/#{q.id}?trace=#{b.id}")
    assert has_element?(view, "#trace-title", "Second")

    view |> element("#queue-trace-#{a.id} a") |> render_click()
    assert_patch(view, ~p"/queues/#{q.id}?trace=#{a.id}")
    assert has_element?(view, "#trace-title", "First")

    {:ok, view, _html} = live(conn, ~p"/queues/#{q.id}?trace=#{other.id}")
    assert has_element?(view, "#trace-title", "First")
  end

  test "trace details show the importer's metadata card", %{conn: conn, source: s, queue: q} do
    add(q, [session(s, "T", [])])
    {:ok, view, _html} = live(conn, ~p"/queues/#{q.id}")

    assert has_element?(view, "#trace-details", "Git branch")
    assert has_element?(view, "#trace-details", "flags-table")
  end

  test "one card per step, with its kind, name and content", %{conn: conn, source: s, queue: q} do
    t =
      session(s, "T", [
        e(0, :user, content: "add a flags table"),
        e(1, :assistant, content: "I'll create the migration first"),
        e(2, :tool_call, name: "Write", call_id: "toolu_1", content: ~s({"file_path": "a.exs"})),
        e(3, :tool_result, name: "Write", call_id: "toolu_1", content: "ok"),
        e(4, :user, content: "that's wrong, tests still fail", is_correction: true)
      ])

    add(q, [t])
    {:ok, view, _html} = live(conn, ~p"/queues/#{q.id}")

    assert has_element?(view, "#event-#{event_id(t, 0)}", "You")
    assert has_element?(view, "#event-#{event_id(t, 0)}", "add a flags table")
    assert has_element?(view, "#event-#{event_id(t, 1)}", "Claude")
    assert has_element?(view, "#event-#{event_id(t, 2)}", "Tool call · Write")
    assert has_element?(view, "#event-#{event_id(t, 2)}", "toolu_1")
    assert has_element?(view, "#event-#{event_id(t, 3)}", "Tool result · Write")
    assert has_element?(view, "#event-#{event_id(t, 4)} [data-correction]")
    refute has_element?(view, "#event-#{event_id(t, 0)} [data-correction]")
  end

  test "an error result is marked", %{conn: conn, source: s, queue: q} do
    t =
      session(s, "T", [
        e(0, :tool_result, name: "Bash", call_id: "x", content: "1 failure", is_error: true),
        e(1, :tool_result, name: "Bash", call_id: "y", content: "ok")
      ])

    add(q, [t])
    {:ok, view, _html} = live(conn, ~p"/queues/#{q.id}")

    assert has_element?(view, "#event-#{event_id(t, 0)}[data-error]")
    refute has_element?(view, "#event-#{event_id(t, 1)}[data-error]")
  end

  test "a subagent is a nested block with its steps and its report", %{
    conn: conn,
    source: s,
    queue: q
  } do
    t =
      session(s, "T", [
        e(0, :subagent, name: "tests", call_id: "s1", content: "Write the tests"),
        e(1, :user, content: "Write the tests", parent_seq: 0),
        e(2, :subagent, name: "helper", call_id: "s2", content: "Look up", parent_seq: 0),
        e(3, :assistant, content: "found it", parent_seq: 2),
        e(4, :tool_result, call_id: "s2", content: "helper report", parent_seq: 0),
        e(5, :tool_result, call_id: "s1", content: "All tests written")
      ])

    add(q, [t])
    {:ok, view, _html} = live(conn, ~p"/queues/#{q.id}")
    sub = "#event-#{event_id(t, 0)}"

    assert has_element?(view, sub, "Subagent · tests")
    assert has_element?(view, sub, "Write the tests")
    refute has_element?(view, "#event-#{event_id(t, 1)}")
    assert has_element?(view, "#{sub} #event-#{event_id(t, 2)} #event-#{event_id(t, 3)}")

    assert has_element?(
             view,
             "#{sub} #event-#{event_id(t, 2)} #event-#{event_id(t, 4)}",
             "Report"
           )

    assert has_element?(view, "#{sub} #event-#{event_id(t, 5)}", "Report")
  end

  test "system cards are there but hidden, with a toggle", %{conn: conn, source: s, queue: q} do
    t =
      session(s, "T", [e(0, :user, content: "hi"), e(1, :system, content: "<system-reminder>x")])

    add(q, [t])
    {:ok, view, _html} = live(conn, ~p"/queues/#{q.id}")

    assert has_element?(view, "#trace-view.hide-system")
    assert has_element?(view, "#event-#{event_id(t, 1)}[data-system]")
    refute has_element?(view, "#event-#{event_id(t, 0)}[data-system]")
    assert has_element?(view, "#toggle-system", "(1)")
  end

  test "big traces load 150 steps at a time as you scroll", %{conn: conn, source: s, queue: q} do
    t = session(s, "T", for(i <- 0..159, do: e(i, :assistant, content: "step #{i}")))
    add(q, [t])
    {:ok, view, _html} = live(conn, ~p"/queues/#{q.id}")

    assert has_element?(view, "#event-#{event_id(t, 149)}")
    refute has_element?(view, "#event-#{event_id(t, 150)}")
    assert has_element?(view, "#events[phx-viewport-bottom]")

    render_hook(view, "load_more", %{})
    assert has_element?(view, "#event-#{event_id(t, 159)}")
    refute has_element?(view, "#events[phx-viewport-bottom]")
  end

  test "very long content is cut", %{conn: conn, source: s, queue: q} do
    t =
      session(s, "T", [e(0, :tool_result, call_id: "x", content: String.duplicate("a", 25_000))])

    add(q, [t])
    {:ok, view, _html} = live(conn, ~p"/queues/#{q.id}")

    assert has_element?(view, "#cut-#{event_id(t, 0)}", "5,000 more characters")
  end

  test "the right column shows your annotation, read-only", %{conn: conn, source: s, queue: q} do
    a = session(s, "A", [])
    b = session(s, "B", [])
    add(q, [a, b])

    {:ok, ann} =
      Reviews.save_annotation(a, "ana", %{
        verdict: :bad,
        whose: :claude_work,
        note: "Claimed tests pass"
      })

    {:ok, mode} = Reviews.create_failure_mode(%{name: "false success"})
    {:ok, _} = Reviews.set_failure_modes(ann, [mode.id])
    {:ok, _} = Reviews.save_annotation(b, "ben", %{verdict: :good})

    {:ok, view, _html} = live(conn, ~p"/queues/#{q.id}")
    assert has_element?(view, "#annotation", "Bad")
    assert has_element?(view, "#annotation", "false success")
    assert has_element?(view, "#annotation", "claude_work")
    assert has_element?(view, "#annotation", "Claimed tests pass")

    {:ok, view, _html} = live(conn, ~p"/queues/#{q.id}?trace=#{b.id}")
    assert has_element?(view, "#annotation", "Not annotated yet")
  end

  test "works before you've set your name", %{source: s, queue: q} do
    add(q, [session(s, "T", [])])
    {:ok, view, _html} = live(Phoenix.ConnTest.build_conn(), ~p"/queues/#{q.id}")
    assert has_element?(view, "#annotation", "Not annotated yet")
  end

  test "an empty queue says so", %{conn: conn, queue: q} do
    {:ok, view, _html} = live(conn, ~p"/queues/#{q.id}")
    assert has_element?(view, "#empty-queue a[href='/traces']")
  end

  test "the Queues page links to each queue", %{conn: conn, queue: q} do
    {:ok, view, _html} = live(conn, ~p"/queues")
    assert has_element?(view, "#queues-#{q.id} a[href='/queues/#{q.id}']")
  end
end
