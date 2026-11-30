defmodule TraceViewerWeb.FailureModesLiveTest do
  use TraceViewerWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import TraceViewer.Fixtures
  alias TraceViewer.Reviews

  # a: bad, slow + wrong, claude_work, opus (queue)   b: bad, slow (queue)
  # c: bad, no mode                                    d: good
  setup %{conn: conn} do
    source = source_fixture(%{name: "Claude Code"})
    week = ~U[2026-11-25 12:00:00Z]
    a = trace_fixture(source, %{title: "A", model: "opus", started_at: week})
    b = trace_fixture(source, %{title: "B", started_at: week})
    c = trace_fixture(source, %{title: "C"})
    d = trace_fixture(source, %{title: "D"})
    {:ok, queue} = Reviews.create_queue(%{name: "Week 48"})
    {:ok, 2} = Reviews.add_traces_to_queue(queue, [a.id, b.id])

    {:ok, slow} = Reviews.create_failure_mode(%{name: "slow"})
    {:ok, wrong} = Reviews.create_failure_mode(%{name: "wrong"})
    {:ok, ann_a} = Reviews.save_annotation(a, "ana", %{verdict: :bad, whose: :claude_work})
    {:ok, ann_b} = Reviews.save_annotation(b, "ana", %{verdict: :bad})
    {:ok, _} = Reviews.save_annotation(c, "ana", %{verdict: :bad})
    {:ok, _} = Reviews.save_annotation(d, "ana", %{verdict: :good})
    {:ok, _} = Reviews.set_failure_modes(ann_a, [slow.id, wrong.id])
    {:ok, _} = Reviews.set_failure_modes(ann_b, [slow.id])

    %{
      conn: init_test_session(conn, %{"reviewer" => "ana"}),
      source: source,
      queue: queue,
      slow: slow,
      wrong: wrong,
      b: b
    }
  end

  test "counts, share of bad and the bad rate, linking to the traces", %{
    conn: conn,
    source: s,
    slow: slow,
    wrong: wrong
  } do
    {:ok, view, _} = live(conn, ~p"/failure-modes")

    assert has_element?(view, "#bad-rate", "Bad rate 75%")
    assert has_element?(view, "#bad-rate", "4 rated · 3 bad")
    assert has_element?(view, "#mode-row-#{slow.id}", "67%")
    assert has_element?(view, "#mode-count-#{slow.id}", "2")
    assert has_element?(view, "#mode-count-#{wrong.id}", "1")
    assert has_element?(view, "#mode-count-none", "1")

    assert has_element?(
             view,
             "#mode-count-#{slow.id}[href='/traces?mode=#{slow.id}&source=#{s.id}&status=bad']"
           )
  end

  test "the scope is in the URL", %{conn: conn, queue: queue, slow: slow} do
    {:ok, view, _} = live(conn, ~p"/failure-modes")

    view |> element("#scope-form") |> render_change(%{scope: %{queue: queue.id}})
    assert_patch(view, ~p"/failure-modes?queue=#{queue.id}")

    assert has_element?(view, "#bad-rate", "2 rated · 2 bad")
    assert has_element?(view, "#mode-count-#{slow.id}", "2")
    refute has_element?(view, "#mode-count-none")
  end

  test "breakdowns by whose and model link to the traces", %{conn: conn, source: s} do
    {:ok, view, _} = live(conn, ~p"/failure-modes")

    assert has_element?(view, "#breakdown-row-0", "Claude work")

    assert has_element?(
             view,
             "#breakdown-row-0 a[href='/traces?source=#{s.id}&status=bad&whose=claude_work']"
           )

    assert has_element?(view, "#breakdown-row-1", "(none)")

    view |> element("#breakdown-tab-model") |> render_click()
    assert_patch(view, ~p"/failure-modes?by=model")
    assert has_element?(view, "#breakdown-row-0", "opus")
  end

  test "weekly trend of the top modes", %{conn: conn, source: s, slow: slow} do
    {:ok, view, _} = live(conn, ~p"/failure-modes")

    assert has_element?(view, "#trend-#{slow.id}", "2")

    href =
      "/traces?dates=custom&from=2026-11-23&mode=#{slow.id}&source=#{s.id}&status=bad&to=2026-11-29"

    assert has_element?(view, "#trend-#{slow.id} a[href='#{href}']")
  end

  test "rename and describe a mode", %{conn: conn, slow: slow} do
    {:ok, view, _} = live(conn, ~p"/failure-modes")

    view |> element("#manage-#{slow.id}") |> render_click()
    assert_patch(view, ~p"/failure-modes?manage=#{slow.id}")

    view
    |> form("#mode-form", failure_mode: %{name: "too slow", description: "Took ages"})
    |> render_submit()

    assert has_element?(view, "#mode-row-#{slow.id}", "too slow")
    assert has_element?(view, "#mode-row-#{slow.id}", "Took ages")
  end

  test "merge keeps history and moves the counts", %{conn: conn, slow: slow, wrong: wrong} do
    {:ok, view, _} = live(conn, ~p"/failure-modes?manage=#{slow.id}")

    view |> form("#merge-form", merge: %{into: wrong.id}) |> render_submit()
    assert_patch(view, ~p"/failure-modes?manage=#{wrong.id}")

    refute has_element?(view, "#mode-row-#{slow.id}")
    assert has_element?(view, "#mode-count-#{wrong.id}", "2")
    assert has_element?(view, "#merged-from", "slow")
  end

  test "split moves the ticked traces to a new mode", %{conn: conn, slow: slow, b: b} do
    {:ok, view, _} = live(conn, ~p"/failure-modes?manage=#{slow.id}")

    view
    |> form("#split-form", split: %{trace_ids: [b.id], new_name: "flaky"})
    |> render_submit()

    flaky = Enum.find(Reviews.list_failure_modes(), &(&1.name == "flaky"))
    assert has_element?(view, "#mode-count-#{slow.id}", "1")
    assert has_element?(view, "#mode-count-#{flaky.id}", "1")
  end

  test "the top bar links here", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/traces")
    assert has_element?(view, "header a[href='/failure-modes']", "Failure modes")
  end
end
