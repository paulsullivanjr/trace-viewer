defmodule TraceViewerWeb.ExportLinksTest do
  use TraceViewerWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import TraceViewer.Fixtures
  alias TraceViewer.Reviews

  setup %{conn: conn} do
    source = source_fixture(%{name: "Claude Code"})
    %{conn: init_test_session(conn, %{"reviewer" => "ana"}), source: source}
  end

  defp href(view, selector) do
    view
    |> element(selector)
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.attribute("href")
    |> List.first()
    |> URI.parse()
  end

  defp query(uri), do: URI.decode_query(uri.query || "")

  test "Traces page: links carry the current filters", %{conn: conn, source: s} do
    {:ok, view, _} = live(conn, ~p"/traces?#{[source: s.id, project: "shop", status: "bad"]}")

    uri = href(view, "#export-menu-annotations")
    assert uri.path == "/export/annotations.csv"
    assert query(uri) == %{"source" => "#{s.id}", "project" => "shop", "status" => "bad"}

    assert query(href(view, "#export-menu-failure-modes"))["project"] == "shop"

    assert has_element?(view, "#export-menu-traces[action='/export/traces.jsonl']")
    assert has_element?(view, "#export-menu-traces input[type=hidden][name=project][value=shop]")
    assert has_element?(view, "#export-menu-traces input[type=checkbox][name=messages]")
    refute has_element?(view, "#export-menu-traces input[type=checkbox][checked]")
  end

  test "Traces page: no export before a source is chosen", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/traces")
    refute has_element?(view, "#export-menu")
  end

  test "Queues page: links follow the chosen queue", %{conn: conn} do
    {:ok, queue} = Reviews.create_queue(%{name: "Q"})

    {:ok, view, _} = live(conn, ~p"/queues")
    assert query(href(view, "#export-menu-annotations")) == %{}

    {:ok, view, _} = live(conn, ~p"/queues?#{[scope: queue.id]}")
    assert query(href(view, "#export-menu-annotations")) == %{"queue" => "#{queue.id}"}
    assert query(href(view, "#export-menu-failure-modes")) == %{"queue" => "#{queue.id}"}
  end

  test "Failure modes page: links follow the scope", %{conn: conn, source: s} do
    {:ok, view, _} = live(conn, ~p"/failure-modes?#{[source: s.id, project: "shop"]}")
    uri = href(view, "#export-menu-failure-modes")
    assert uri.path == "/export/failure-modes.csv"
    assert query(uri) == %{"source" => "#{s.id}", "project" => "shop"}
  end
end
