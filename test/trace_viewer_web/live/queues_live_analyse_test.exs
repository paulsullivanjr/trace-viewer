defmodule TraceViewerWeb.QueuesLiveAnalyseTest do
  use TraceViewerWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import TraceViewer.Fixtures
  alias TraceViewer.Reviews

  setup %{conn: conn} do
    source = source_fixture(%{name: "Claude Code"})
    [a, b, c] = for _ <- 1..3, do: trace_fixture(source)
    {:ok, queue} = Reviews.create_queue(%{name: "Week 48"})
    {:ok, 2} = Reviews.add_traces_to_queue(queue, [a.id, b.id])
    {:ok, slow} = Reviews.create_failure_mode(%{name: "slow"})
    {:ok, ann_a} = Reviews.save_annotation(a, "ana", %{verdict: :bad, note: "took ages"})
    {:ok, _} = Reviews.set_failure_modes(ann_a, [slow.id])
    {:ok, ann_b} = Reviews.save_annotation(b, "ana", %{verdict: :bad, note: "vague ask"})
    {:ok, ann_c} = Reviews.save_annotation(c, "ana", %{verdict: :bad, note: "unclear task"})

    %{
      conn: init_test_session(conn, %{"reviewer" => "ana"}),
      source: source,
      queue: queue,
      slow: slow,
      ann_b: ann_b,
      ann_c: ann_c
    }
  end

  test "All shows the failure-mode tags with counts, linking to the traces", %{
    conn: conn,
    source: s,
    slow: slow
  } do
    {:ok, view, _} = live(conn, ~p"/queues")

    assert has_element?(view, "#mode-tag-#{slow.id}", "1")

    assert has_element?(
             view,
             "#mode-tag-#{slow.id}[href='/traces?mode=#{slow.id}&source=#{s.id}']"
           )

    assert has_element?(view, "#mode-tag-none", "2")
    assert has_element?(view, "#notes-count", "3 bad traces")
  end

  test "choosing a queue narrows the counts and the links", %{
    conn: conn,
    source: s,
    queue: q
  } do
    {:ok, view, _} = live(conn, ~p"/queues")

    view |> element("#scope-form") |> render_change(%{analyse: %{scope: q.id}})
    assert_patch(view, ~p"/queues?scope=#{q.id}")

    assert has_element?(view, "#mode-tag-none", "1")
    assert has_element?(view, "#notes-count", "2 bad traces")

    assert has_element?(
             view,
             "#mode-tag-none[href='/traces?mode=none&queue=#{q.id}&source=#{s.id}']"
           )
  end

  test "categorise shows suggestions and accepting one tags the annotations", %{
    conn: conn,
    ann_b: b,
    ann_c: c
  } do
    {:ok, view, _} = live(conn, ~p"/queues")
    view |> element("#categorise-button") |> render_click()
    render_async(view)

    assert [%{id: id, name: "vague brief"}] = Reviews.latest_categorisation(:all).suggestions
    assert has_element?(view, "#suggestion-#{id}")
    # Nothing tagged yet.
    assert Reviews.get_annotation(b.trace_id, "ana").failure_modes == []

    view
    |> form("#accept-#{id}", suggestion: %{name: "unclear brief"})
    |> render_submit()

    refute has_element?(view, "#suggestion-#{id}")
    [mode] = Reviews.get_annotation(c.trace_id, "ana").failure_modes
    assert mode.name == "unclear brief"
    assert has_element?(view, "#mode-tag-#{mode.id}", "3")
  end

  test "reject and merge change only the suggestions", %{conn: conn, ann_b: b} do
    {:ok, run} = Reviews.create_categorisation(%{})
    {:ok, _} = Reviews.update_categorisation(run, %{status: :done})
    {:ok, s1} = Reviews.add_suggestion(run, %{name: "one", annotation_ids: [b.id]})
    {:ok, s2} = Reviews.add_suggestion(run, %{name: "two", annotation_ids: []})
    {:ok, s3} = Reviews.add_suggestion(run, %{name: "three", annotation_ids: []})

    {:ok, view, _} = live(conn, ~p"/queues")

    view |> element("#merge-#{s1.id}") |> render_change(%{merge: %{from: s1.id, into: s2.id}})
    refute has_element?(view, "#suggestion-#{s1.id}")
    assert has_element?(view, "#suggestion-#{s2.id}", "1 trace")

    view |> element("#reject-#{s3.id}") |> render_click()
    refute has_element?(view, "#suggestion-#{s3.id}")

    assert Reviews.get_annotation(b.trace_id, "ana").failure_modes == []
  end

  test "a failing claude shows an error and no suggestions", %{conn: conn, ann_b: b} do
    {:ok, _} =
      Reviews.save_annotation(%TraceViewer.Traces.Trace{id: b.trace_id}, "ana", %{note: "FAIL"})

    {:ok, view, _} = live(conn, ~p"/queues")
    view |> element("#categorise-button") |> render_click()

    assert render_async(view) =~ "Categorise failed"
    refute has_element?(view, "#suggestions")
  end
end
