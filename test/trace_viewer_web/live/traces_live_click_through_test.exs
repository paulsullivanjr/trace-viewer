defmodule TraceViewerWeb.TracesLiveClickThroughTest do
  use TraceViewerWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import TraceViewer.Fixtures
  alias TraceViewer.Reviews

  setup %{conn: conn} do
    source = source_fixture(%{name: "Claude Code"})
    tagged = trace_fixture(source, %{title: "tagged", started_at: DateTime.utc_now(:second)})
    _other = trace_fixture(source, %{title: "other", started_at: DateTime.utc_now(:second)})
    {:ok, mode} = Reviews.create_failure_mode(%{name: "false success"})
    {:ok, a} = Reviews.save_annotation(tagged, "ana", %{verdict: :bad})
    {:ok, _} = Reviews.set_failure_modes(a, [mode.id])
    {:ok, queue} = Reviews.create_queue(%{name: "Week 48"})
    {:ok, 1} = Reviews.add_traces_to_queue(queue, [tagged.id])

    %{
      conn: init_test_session(conn, %{"reviewer" => "ana"}),
      source: source,
      mode: mode,
      queue: queue,
      tagged: tagged
    }
  end

  test "shows only the matching traces with the mode and queue as chips", %{
    conn: conn,
    source: s,
    mode: mode,
    queue: queue,
    tagged: tagged
  } do
    {:ok, view, _} = live(conn, ~p"/traces?#{%{source: s.id, mode: mode.id, queue: queue.id}}")

    assert has_element?(view, "#scope-mode", "false success")
    assert has_element?(view, "#scope-queue", "Week 48")
    assert has_element?(view, "#traces-#{tagged.id}")

    assert view
           |> element("#traces")
           |> render()
           |> LazyHTML.from_fragment()
           |> LazyHTML.query("[id^='traces-']")
           |> Enum.count() == 1

    view |> element("#clear-mode") |> render_click()
    assert_patch(view, ~p"/traces?#{%{source: s.id, queue: queue.id}}")
    refute has_element?(view, "#scope-mode")
  end

  test "with no source yet the chips stay and the source link keeps them", %{
    conn: conn,
    source: s
  } do
    {:ok, view, _} = live(conn, ~p"/traces?#{%{mode: "none"}}")
    assert has_element?(view, "#scope-mode", "no failure mode yet")
    assert has_element?(view, "#source-#{s.id}[href='/traces?mode=none&source=#{s.id}']")
  end
end
