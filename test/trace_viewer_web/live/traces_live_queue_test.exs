defmodule TraceViewerWeb.TracesLiveQueueTest do
  @moduledoc "Selecting traces on the Traces page and adding them to a queue (step 4)."
  use TraceViewerWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import TraceViewer.Fixtures
  alias TraceViewer.Reviews

  setup %{conn: conn} do
    source = source_fixture(%{name: "Claude Code"})
    %{conn: init_test_session(conn, %{"reviewer" => "ana"}), source: source}
  end

  defp make_trace(source, attrs \\ %{}),
    do: trace_fixture(source, Map.put_new(attrs, :started_at, DateTime.utc_now(:second)))

  defp traces_path(source, params \\ %{}), do: ~p"/traces?#{Map.put(params, "source", source.id)}"

  defp select(view, trace), do: view |> element("#select-#{trace.id}") |> render_click()
  defp selected_count(view), do: view |> element("#selected-count") |> render()

  defp open_panel(view) do
    view |> element("#open-add-to-queue") |> render_click()
    assert has_element?(view, "#add-to-queue")
  end

  describe "selecting" do
    test "Add to queue is disabled until something is selected", %{conn: conn, source: s} do
      t = make_trace(s)
      {:ok, view, _html} = live(conn, traces_path(s))

      assert has_element?(view, "#open-add-to-queue[disabled]")
      select(view, t)
      refute has_element?(view, "#open-add-to-queue[disabled]")
      assert selected_count(view) =~ "1 selected"

      select(view, t)
      assert has_element?(view, "#open-add-to-queue[disabled]")
    end

    test "select all takes every matching trace, not just the loaded page", %{
      conn: conn,
      source: s
    } do
      traces =
        for i <- 1..55,
            do:
              make_trace(s, %{
                title: "t#{i}",
                started_at: DateTime.add(~U[2026-11-01 00:00:00Z], i, :hour)
              })

      make_trace(source_fixture(%{root_path: "/other"}))

      {:ok, view, _html} = live(conn, traces_path(s))
      view |> element("#select-all") |> render_click()

      assert selected_count(view) =~ "55 selected"
      newest = List.last(traces)
      assert has_element?(view, "#select-#{newest.id}[checked]")

      # Again: clears.
      view |> element("#select-all") |> render_click()
      assert has_element?(view, "#open-add-to-queue[disabled]")
      refute has_element?(view, "#select-#{newest.id}[checked]")
    end

    test "changing a filter clears the selection", %{conn: conn, source: s} do
      t = make_trace(s)
      {:ok, view, _html} = live(conn, traces_path(s))
      select(view, t)

      view |> element("#status-unannotated") |> render_click()
      assert has_element?(view, "#open-add-to-queue[disabled]")
    end
  end

  describe "adding to a queue" do
    test "to an existing queue; the selection is then cleared", %{conn: conn, source: s} do
      # Newest first on screen: c, b, a.
      [a, b, c] =
        for i <- 1..3,
            do: make_trace(s, %{started_at: DateTime.add(~U[2026-11-01 00:00:00Z], i, :hour)})

      {:ok, queue} = Reviews.create_queue(%{name: "Week 48", source_id: s.id})
      {:ok, 1} = Reviews.add_traces_to_queue(queue, [a.id])

      {:ok, view, _html} = live(conn, traces_path(s))
      for t <- [a, b, c], do: select(view, t)
      open_panel(view)
      view |> element("#add-to-queue-#{queue.id}") |> render_click()

      assert has_element?(view, "#flash-info", "Added 2 traces to Week 48 (1 was already in it)")
      # a was already there; the new ones follow in the order they were listed.
      assert Enum.map(Reviews.list_queue_traces(queue), & &1.id) == [a.id, c.id, b.id]
      refute has_element?(view, "#add-to-queue")
      assert has_element?(view, "#open-add-to-queue[disabled]")
      refute has_element?(view, "#select-#{b.id}[checked]")
    end

    test "to a new queue, which gets the current source", %{conn: conn, source: s} do
      [a, b] = for _ <- 1..2, do: make_trace(s)

      {:ok, view, _html} = live(conn, traces_path(s))
      select(view, a)
      select(view, b)
      open_panel(view)

      view
      |> form("#new-queue-form", new_queue: %{name: "Flag service, week 48"})
      |> render_submit()

      assert [%{queue: queue, total: 2}] = Reviews.list_queues_with_counts("ana")
      assert queue.name == "Flag service, week 48"
      assert queue.source_id == s.id
      assert has_element?(view, "#flash-info", "Added 2 traces to Flag service, week 48")
    end

    test "a new queue needs a name", %{conn: conn, source: s} do
      t = make_trace(s)
      {:ok, view, _html} = live(conn, traces_path(s))
      select(view, t)
      open_panel(view)

      view |> form("#new-queue-form", new_queue: %{name: "  "}) |> render_submit()

      assert has_element?(view, "#new-queue-form", "can't be blank")
      assert Reviews.list_queues() == []
    end

    test "the picker only offers queues for this source or for any source", %{
      conn: conn,
      source: s
    } do
      t = make_trace(s)
      {:ok, mine} = Reviews.create_queue(%{name: "Mine", source_id: s.id})
      {:ok, any} = Reviews.create_queue(%{name: "Any"})

      {:ok, theirs} =
        Reviews.create_queue(%{name: "Theirs", source_id: source_fixture(%{root_path: "/o"}).id})

      {:ok, view, _html} = live(conn, traces_path(s))
      select(view, t)
      open_panel(view)

      assert has_element?(view, "#add-to-queue-#{mine.id}")
      assert has_element?(view, "#add-to-queue-#{any.id}")
      refute has_element?(view, "#add-to-queue-#{theirs.id}")
    end

    test "a queue id that isn't offered is refused", %{conn: conn, source: s} do
      t = make_trace(s)

      {:ok, theirs} =
        Reviews.create_queue(%{name: "Theirs", source_id: source_fixture(%{root_path: "/o"}).id})

      {:ok, view, _html} = live(conn, traces_path(s))
      select(view, t)
      render_click(view, "add_to_queue", %{"queue" => to_string(theirs.id)})

      assert Reviews.list_queue_traces(theirs) == []
    end

    test "the panel closes", %{conn: conn, source: s} do
      t = make_trace(s)
      {:ok, view, _html} = live(conn, traces_path(s))
      select(view, t)
      open_panel(view)

      view |> element("#close-add-to-queue") |> render_click()
      refute has_element?(view, "#add-to-queue")
    end
  end

  test "the hotkey hook is attached to the list", %{conn: conn, source: s} do
    make_trace(s)
    {:ok, view, _html} = live(conn, traces_path(s))
    assert has_element?(view, "#traces-page[phx-hook]")
  end
end
