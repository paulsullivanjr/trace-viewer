defmodule TraceViewerWeb.TracesLiveImportTest do
  # Not async: the import runs in a background task that shares the sandbox.
  use TraceViewerWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import TraceViewer.Fixtures
  import TraceViewer.ImportHelpers
  alias TraceViewer.Imports

  @fixtures Path.expand("test/fixtures/claude_code/projects")

  setup %{conn: conn} do
    source = source_fixture(%{root_path: @fixtures})
    %{conn: init_test_session(conn, %{"reviewer" => "ana"}), source: source}
  end

  test "no import button until a source is picked", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/traces")
    refute has_element?(view, "#import-new-sessions")
  end

  test "Import new sessions imports the source, then reloads the list", %{
    conn: conn,
    source: source
  } do
    Imports.subscribe()
    {:ok, view, _html} = live(conn, ~p"/traces?#{%{"source" => source.id}}")
    refute has_element?(view, "#traces > [id^='traces-']")

    view |> element("#import-new-sessions") |> render_click()
    wait_for_import(source.id)

    assert has_element?(view, "#traces > [id^='traces-']")
    assert render(view) =~ "7 new, 0 changed, 0 unchanged"
  end

  test "shows progress and disables the button while importing", %{conn: conn, source: source} do
    {:ok, view, _html} = live(conn, ~p"/traces?#{%{"source" => source.id}}")

    send(view.pid, {:import_progress, source.id, %{done: 2, total: 7}})

    assert has_element?(view, "#import-new-sessions[disabled]", "Importing… 2 / 7")
  end

  test "ignores imports of other sources", %{conn: conn, source: source} do
    other = source_fixture(%{root_path: "/tmp/other"})
    {:ok, view, _html} = live(conn, ~p"/traces?#{%{"source" => source.id}}")

    send(view.pid, {:import_progress, other.id, %{done: 2, total: 7}})

    assert has_element?(view, "#import-new-sessions:not([disabled])")
  end
end
