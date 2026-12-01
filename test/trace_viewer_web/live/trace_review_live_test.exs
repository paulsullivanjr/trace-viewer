defmodule TraceViewerWeb.TraceReviewLiveTest do
  @moduledoc "One trace on its own, opened from the Traces page (no queue)."
  use TraceViewerWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import TraceViewer.Fixtures
  alias TraceViewer.{Reviews, Traces}

  setup %{conn: conn} do
    source = source_fixture()

    {:ok, trace} =
      Traces.save_trace(source, %{external_id: "s-1", title: "Add flags table"}, [
        %{seq: 0, kind: :user, content: "add a flags table"}
      ])

    %{conn: init_test_session(conn, %{"reviewer" => "ana"}), source: source, trace: trace}
  end

  test "shows the trace and the annotation panel, without a queue list",
       %{conn: conn, trace: trace} do
    {:ok, view, _html} = live(conn, ~p"/traces/#{trace.id}")

    assert has_element?(view, "#trace-title", "Add flags table")
    assert has_element?(view, "#annotation")
    refute has_element?(view, "#queue-traces")
  end

  test "annotates with the same keys as the queue review", %{conn: conn, trace: trace} do
    {:ok, view, _html} = live(conn, ~p"/traces/#{trace.id}")

    view |> element("#queue-review") |> render_hook("key", %{"key" => "b"})

    assert has_element?(view, "#verdict-bad[aria-pressed=true]")
    assert Reviews.get_annotation(trace.id, "ana").verdict == :bad

    # No neighbours to move to: j and k do nothing.
    view |> element("#queue-review") |> render_hook("key", %{"key" => "j"})
    assert has_element?(view, "#trace-title", "Add flags table")
  end

  test "each card on the Traces page links to its trace", %{conn: conn, source: s, trace: t} do
    {:ok, view, _html} = live(conn, ~p"/traces?source=#{s.id}")

    assert has_element?(view, "#traces-#{t.id} a[href='/traces/#{t.id}']")
  end
end
