defmodule TraceViewerWeb.QueuesLiveTest do
  use TraceViewerWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import TraceViewer.Fixtures
  alias TraceViewer.Reviews

  setup %{conn: conn} do
    %{
      conn: init_test_session(conn, %{"reviewer" => "ana"}),
      source: source_fixture(%{name: "Claude Code"})
    }
  end

  test "an empty state points to the Traces page", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/queues")
    assert has_element?(view, "#no-queues a[href='/traces']")
  end

  test "Queues is live in the top bar", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/queues")
    assert has_element?(view, "header a[href='/queues']")
  end

  test "each queue shows its size and the reviewer's progress and bad count", %{
    conn: conn,
    source: s
  } do
    [a, b, c, d] = for _ <- 1..4, do: trace_fixture(s)

    {:ok, queue} =
      Reviews.create_queue(%{
        name: "Flag service, week 48",
        description: "Sessions from the flags work"
      })

    {:ok, 4} = Reviews.add_traces_to_queue(queue, [a.id, b.id, c.id, d.id])
    {:ok, _} = Reviews.save_annotation(a, "ana", %{verdict: :bad})
    {:ok, _} = Reviews.save_annotation(b, "ana", %{verdict: :good})
    {:ok, _} = Reviews.save_annotation(c, "ben", %{verdict: :bad})

    {:ok, view, _html} = live(conn, ~p"/queues")
    card = "#queues-#{queue.id}"

    assert has_element?(view, card, "Flag service, week 48")
    assert has_element?(view, card, "Sessions from the flags work")
    assert has_element?(view, card, "4 traces")
    assert has_element?(view, card, "2 annotated")
    assert has_element?(view, card, "1 bad")
    assert has_element?(view, "#{card} [role='progressbar'][aria-valuenow='50']")
  end

  test "a new queue: name required, source optional", %{conn: conn, source: s} do
    {:ok, view, _html} = live(conn, ~p"/queues")
    view |> element("#new-queue-button") |> render_click()

    view |> form("#queue-form", queue: %{name: ""}) |> render_submit()
    assert has_element?(view, "#queue-form", "can't be blank")

    view
    |> form("#queue-form",
      queue: %{name: "Harness tasks 1–20", description: "First batch", source_id: s.id}
    )
    |> render_submit()

    assert [%{queue: queue, total: 0}] = Reviews.list_queues_with_counts("ana")

    assert {queue.name, queue.description, queue.source_id} ==
             {"Harness tasks 1–20", "First batch", s.id}

    assert has_element?(view, "#queues-#{queue.id}", "0 traces")
    refute has_element?(view, "#queue-form")
  end

  test "a new queue without a source", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/queues")
    view |> element("#new-queue-button") |> render_click()
    view |> form("#queue-form", queue: %{name: "Mixed", source_id: ""}) |> render_submit()

    assert [%{queue: %{source_id: nil}}] = Reviews.list_queues_with_counts("ana")
  end
end
