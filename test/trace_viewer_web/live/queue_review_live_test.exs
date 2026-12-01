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

  defp ann(trace), do: Reviews.get_annotation(trace.id, "ana")
  defp key(view, k), do: view |> element("#queue-review") |> render_hook("key", %{"key" => k})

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
    assert has_element?(view, "#toggle-system kbd", "c")
  end

  test "hotkeys without a button are hinted above the trace", %{conn: conn, source: s, queue: q} do
    add(q, [session(s, "T", [])])
    {:ok, view, _html} = live(conn, ~p"/queues/#{q.id}")

    for k <- ["e / E", "o", "u", "?"], do: assert(has_element?(view, "#hotkey-hints kbd", k))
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

  test "Show all loads a cut card's full content", %{conn: conn, source: s, queue: q} do
    content = String.duplicate("a", 25_000) <> "THE END"
    t = session(s, "T", [e(0, :tool_result, call_id: "x", content: content)])
    add(q, [t])
    {:ok, view, _html} = live(conn, ~p"/queues/#{q.id}")
    id = event_id(t, 0)

    refute has_element?(view, "#content-#{id}", "THE END")
    view |> element("#show-all-#{id}") |> render_click()

    assert has_element?(view, "#content-#{id}", "THE END")
    refute has_element?(view, "#cut-#{id}")
  end

  test "the right column shows your saved annotation", %{conn: conn, source: s, queue: q} do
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
    assert has_element?(view, "#verdict-bad[aria-pressed=true]")
    assert has_element?(view, "#mode-#{mode.id}[aria-pressed=true]", "false success")
    assert has_element?(view, "#annotation_whose option[selected][value=claude_work]")
    assert has_element?(view, "#annotation_note", "Claimed tests pass")

    # ben's verdict isn't ana's
    {:ok, view, _html} = live(conn, ~p"/queues/#{q.id}?trace=#{b.id}")
    refute has_element?(view, "[id^=verdict-][aria-pressed=true]")
  end

  describe "annotating" do
    setup %{source: s, queue: q} do
      a = session(s, "A", [])
      b = session(s, "B", [])
      c = session(s, "C", [])
      add(q, [a, b, c])
      %{a: a, b: b, c: c}
    end

    test "Good / Bad / Skip by click and by key; the status mark follows",
         %{conn: conn, queue: q, a: a} do
      {:ok, view, _html} = live(conn, ~p"/queues/#{q.id}")

      view |> element("#verdict-good") |> render_click()
      assert ann(a).verdict == :good
      assert has_element?(view, "#verdict-good[aria-pressed=true]")
      assert has_element?(view, "#queue-trace-#{a.id} [data-status=good]")
      assert has_element?(view, "#saved", "Saved")

      key(view, "b")
      assert ann(a).verdict == :bad
      assert has_element?(view, "#queue-trace-#{a.id} [data-status=bad]")

      key(view, "s")
      assert ann(a).verdict == :skip
    end

    test "failure modes toggle by click and by number; new mode tags the trace",
         %{conn: conn, queue: q, a: a} do
      {:ok, m1} = Reviews.create_failure_mode(%{name: "a mode"})
      {:ok, m2} = Reviews.create_failure_mode(%{name: "b mode"})
      {:ok, view, _html} = live(conn, ~p"/queues/#{q.id}")

      assert has_element?(view, "#mode-#{m2.id}", "2")
      view |> element("#mode-#{m1.id}") |> render_click()
      assert Enum.map(ann(a).failure_modes, & &1.id) == [m1.id]
      assert has_element?(view, "#mode-#{m1.id}[aria-pressed=true]")

      key(view, "1")
      assert ann(a).failure_modes == []
      key(view, "2")
      assert Enum.map(ann(a).failure_modes, & &1.id) == [m2.id]
      # no mode 9: nothing happens
      key(view, "9")

      view |> form("#new-mode-form", %{"name" => "did extra work"}) |> render_submit()
      assert "did extra work" in Enum.map(ann(a).failure_modes, & &1.name)
      assert has_element?(view, "#failure-modes [aria-pressed=true]", "did extra work")
    end

    test "whose by select and by w; note autosaves", %{conn: conn, queue: q, a: a} do
      {:ok, view, _html} = live(conn, ~p"/queues/#{q.id}")

      view
      |> form("#annotation-form", %{"annotation" => %{"whose" => "not_claude"}})
      |> render_change()

      assert ann(a).whose == :not_claude

      key(view, "w")
      assert ann(a).whose == nil
      key(view, "w")
      assert ann(a).whose == :claude_work

      view
      |> form("#annotation-form", %{"annotation" => %{"note" => "Claimed tests pass"}})
      |> render_change()

      assert ann(a).note == "Claimed tests pass"
      assert ann(a).whose == :claude_work
    end

    test "the ideal output autosaves and shows again on return", %{conn: conn, queue: q, a: a} do
      {:ok, view, _html} = live(conn, ~p"/queues/#{q.id}")
      ideal = "Run mix test, then say \"1 failure\", not \"done\""

      view
      |> form("#annotation-form", %{"annotation" => %{"ideal_output" => ideal}})
      |> render_change()

      assert ann(a).ideal_output == ideal

      {:ok, view, _html} = live(conn, ~p"/queues/#{q.id}")
      assert has_element?(view, "#annotation_ideal_output", "Run mix test")
    end

    test "review fields use the open / axial coding labels", %{conn: conn, queue: q} do
      {:ok, view, _html} = live(conn, ~p"/queues/#{q.id}")
      assert has_element?(view, "#annotation h3", "Pass / Fail")
      assert has_element?(view, "#annotation h3", "Axial code (failure mode)")
      assert has_element?(view, "label[for=annotation_note]", "Open code (note)")
      assert has_element?(view, "label[for=annotation_ideal_output]", "Ideal output")
    end

    test "Back / Next and j / k / u move through the queue",
         %{conn: conn, queue: q, a: a, b: b, c: c} do
      {:ok, _} = Reviews.save_annotation(b, "ana", %{verdict: :good})
      {:ok, view, _html} = live(conn, ~p"/queues/#{q.id}")

      refute has_element?(view, "#back[href]")
      view |> element("#next") |> render_click()
      assert_patch(view, ~p"/queues/#{q.id}?trace=#{b.id}")

      key(view, "j")
      assert_patch(view, ~p"/queues/#{q.id}?trace=#{c.id}")
      refute has_element?(view, "#next[href]")
      key(view, "k")
      assert_patch(view, ~p"/queues/#{q.id}?trace=#{b.id}")

      # u skips b (annotated) and wraps: from c to a
      {:ok, view, _html} = live(conn, ~p"/queues/#{q.id}?trace=#{c.id}")
      key(view, "u")
      assert_patch(view, ~p"/queues/#{q.id}?trace=#{a.id}")
    end

    test "u says so when everything is annotated", %{conn: conn, queue: q, a: a, b: b, c: c} do
      for t <- [a, b, c], do: {:ok, _} = Reviews.save_annotation(t, "ana", %{verdict: :good})
      {:ok, view, _html} = live(conn, ~p"/queues/#{q.id}")
      assert key(view, "u") =~ "Every trace in this queue is annotated"
    end

    test "Unannotated only hides annotated traces but keeps the open one",
         %{conn: conn, queue: q, a: a, b: b, c: c} do
      {:ok, _} = Reviews.save_annotation(b, "ana", %{verdict: :good})
      {:ok, view, _html} = live(conn, ~p"/queues/#{q.id}")

      view |> element("#unannotated-toggle") |> render_click()
      assert_patch(view, ~p"/queues/#{q.id}?trace=#{a.id}&unannotated=1")
      refute has_element?(view, "#queue-trace-#{b.id}")

      # rating the open trace keeps it listed; Next skips b and keeps the filter
      key(view, "g")
      assert has_element?(view, "#queue-trace-#{a.id}")
      key(view, "j")
      assert_patch(view, ~p"/queues/#{q.id}?trace=#{c.id}&unannotated=1")
      refute has_element?(view, "#queue-trace-#{a.id}")
    end

    test "harness traces offer the harness whose choices", %{conn: conn} do
      harness = source_fixture(%{kind: :harness, name: "Harness", root_path: "/tmp/h"})
      t = session(harness, "Task 1", [])
      {:ok, hq} = Reviews.create_queue(%{name: "H"})
      add(hq, [t])

      {:ok, view, _html} = live(conn, ~p"/queues/#{hq.id}")
      assert has_element?(view, "#annotation_whose option[value=harness]")
      refute has_element?(view, "#annotation_whose option[value=claude_work]")
    end
  end

  describe "first problem (step 7)" do
    setup %{source: s, queue: q} do
      t =
        session(s, "T", [
          e(0, :user, content: "add a flags table"),
          e(1, :subagent, name: "tests", call_id: "s1", content: "Write the tests"),
          e(2, :assistant, content: "done", parent_seq: 1),
          e(3, :assistant, content: "Done: all tests pass.")
        ])

      add(q, [t])
      %{t: t}
    end

    defp pin(view, id), do: view |> element("#queue-review") |> render_hook("pin", %{"id" => id})

    test "clicking a card's pin pins it; clicking again unpins", %{conn: conn, queue: q, t: t} do
      {:ok, view, _html} = live(conn, ~p"/queues/#{q.id}")
      card = "#event-#{event_id(t, 3)}"
      assert has_element?(view, "#first-problem", "Not pinned")

      view |> element("#{card} [data-pin]") |> render_click()
      assert ann(t).first_problem_event_id == event_id(t, 3)
      assert has_element?(view, "#{card}[data-pinned]")
      assert has_element?(view, "#first-problem a[href='#{card}']", "step 4")

      view |> element("#{card} [data-pin]") |> render_click()
      assert ann(t).first_problem_event_id == nil
      refute has_element?(view, "#{card}[data-pinned]")
      assert has_element?(view, "#first-problem", "Not pinned")
    end

    test "x (the hook's pin event) moves the pin, also into a subagent",
         %{conn: conn, queue: q, t: t} do
      {:ok, view, _html} = live(conn, ~p"/queues/#{q.id}")

      pin(view, event_id(t, 0))
      assert has_element?(view, "#event-#{event_id(t, 0)}[data-pinned]")

      pin(view, event_id(t, 2))
      refute has_element?(view, "#event-#{event_id(t, 0)}[data-pinned]")
      assert has_element?(view, "#event-#{event_id(t, 2)}[data-pinned]")
      assert has_element?(view, "#first-problem", "step 3")
    end

    test "the unpin button in the panel clears it", %{conn: conn, queue: q, t: t} do
      {:ok, _} = Reviews.toggle_first_problem(t, "ana", event_id(t, 3))
      {:ok, view, _html} = live(conn, ~p"/queues/#{q.id}")
      assert has_element?(view, "#event-#{event_id(t, 3)}[data-pinned]")

      view |> element("#unpin") |> render_click()
      assert ann(t).first_problem_event_id == nil
      refute has_element?(view, "[data-pinned]")
    end

    test "x with nothing selected, or another trace's event, says so",
         %{conn: conn, source: s, queue: q, t: t} do
      other = session(s, "Other", [e(0, :user, content: "hi")])
      {:ok, view, _html} = live(conn, ~p"/queues/#{q.id}")

      assert pin(view, nil) =~ "Select a card first"
      pin(view, event_id(other, 0))
      assert ann(t) == nil
    end
  end

  test "works before you've set your name", %{source: s, queue: q} do
    add(q, [session(s, "T", [])])
    {:ok, view, _html} = live(Phoenix.ConnTest.build_conn(), ~p"/queues/#{q.id}")
    assert view |> element("#verdict-good") |> render_click() =~ "Set your name"
  end

  test "an empty queue says so", %{conn: conn, queue: q} do
    {:ok, view, _html} = live(conn, ~p"/queues/#{q.id}")
    assert has_element?(view, "#empty-queue a[href='/traces']")
  end

  test "the Queues page links to each queue", %{conn: conn, queue: q} do
    {:ok, view, _html} = live(conn, ~p"/queues")
    assert has_element?(view, "#queues-#{q.id} a[href='/queues/#{q.id}']")
  end

  test "a second tab on the same trace sees the first tab's changes", %{
    conn: conn,
    source: s,
    queue: q
  } do
    a = session(s, "Add flags table", [e(0, :user, content: "add a flags table")])
    add(q, [a])

    {:ok, tab_a, _} = live(conn, ~p"/queues/#{q.id}?trace=#{a.id}")
    {:ok, tab_b, _} = live(conn, ~p"/queues/#{q.id}?trace=#{a.id}")

    key(tab_a, "b")
    tab_a |> form("#annotation-form", annotation: %{note: "from tab A"}) |> render_change()

    assert has_element?(tab_b, "#verdict-bad[aria-pressed=true]")
    assert has_element?(tab_b, "#annotation_note", "from tab A")
    assert has_element?(tab_b, "#queue-trace-#{a.id} [data-status='bad']")
  end
end
