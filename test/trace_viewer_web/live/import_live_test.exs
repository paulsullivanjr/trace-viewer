defmodule TraceViewerWeb.ImportLiveTest do
  # Not async: imports run in a background task that shares the sandbox.
  use TraceViewerWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import TraceViewer.Fixtures
  import TraceViewer.ImportHelpers
  alias TraceViewer.{Imports, Traces}

  @fixtures Path.expand("test/fixtures/claude_code/projects")

  setup %{conn: conn} do
    %{conn: init_test_session(conn, %{"reviewer" => "ana"})}
  end

  test "Import is live in the top bar", %{conn: conn} do
    source_fixture(%{root_path: @fixtures})
    {:ok, view, _html} = live(conn, ~p"/import")
    assert has_element?(view, "header a[href='/import']")
  end

  test "with no sources, the Claude Code source is added for ~/.claude/projects", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/import")

    assert [source] = Traces.list_sources()
    assert has_element?(view, "#source-#{source.id}-root", Path.expand("~/.claude/projects"))
    assert has_element?(view, "#source-#{source.id}-last", "Never")
  end

  test "each source shows its root folder, last import time and an Import now button", %{
    conn: conn
  } do
    source = source_fixture(%{root_path: @fixtures})
    {:ok, view, _html} = live(conn, ~p"/import")

    assert has_element?(view, "#source-#{source.id}-root", @fixtures)
    assert has_element?(view, "#source-#{source.id}-last", "Never")
    assert has_element?(view, "#import-#{source.id}:not([disabled])", "Import now")
  end

  test "Import now runs in the background and shows the counts", %{conn: conn} do
    source = source_fixture(%{root_path: @fixtures})
    source_id = source.id
    Imports.subscribe()
    {:ok, view, _html} = live(conn, ~p"/import")

    view |> element("#import-#{source.id}") |> render_click()
    wait_for_import(source_id)

    assert has_element?(view, "#import-result-#{source.id}", "7 new")
    assert has_element?(view, "#import-result-#{source.id}", "0 changed")
    assert has_element?(view, "#import-result-#{source.id}", "0 unchanged")
    refute has_element?(view, "#source-#{source.id}-last", "Never")
  end

  test "shows live progress and disables the button while importing", %{conn: conn} do
    source = source_fixture(%{root_path: @fixtures})
    {:ok, view, _html} = live(conn, ~p"/import")

    progress = %{done: 3, total: 7, new: 2, changed: 1, unchanged: 0, skipped: 0, failed: 0}
    send(view.pid, {:import_progress, source.id, progress})

    assert has_element?(view, "#import-progress-#{source.id}", "3 / 7")
    assert has_element?(view, "#import-progress-#{source.id}", "2 new")
    assert has_element?(view, "#import-#{source.id}[disabled]")
  end

  test "lists the sessions that failed", %{conn: conn} do
    source = source_fixture(%{root_path: @fixtures})
    {:ok, view, _html} = live(conn, ~p"/import")

    result = %{
      new: 1,
      changed: 0,
      unchanged: 0,
      skipped: 0,
      failed: 1,
      failures: [{"/x/bad.jsonl", "permission denied"}]
    }

    send(view.pid, {:import_finished, source.id, result})

    assert has_element?(view, "#import-result-#{source.id}", "1 failed")
    assert has_element?(view, "#import-failures-#{source.id}", "/x/bad.jsonl")
  end

  test "an import already running shows as running when the page opens", %{conn: conn} do
    source = source_fixture(%{root_path: @fixtures})
    # Stand in for a running import by holding the source's registry key.
    {:ok, _} = Registry.register(TraceViewer.ImportRegistry, source.id, nil)

    {:ok, view, _html} = live(conn, ~p"/import")

    assert has_element?(view, "#import-#{source.id}[disabled]")
    assert has_element?(view, "#import-progress-#{source.id}", "Importing")
  end
end
