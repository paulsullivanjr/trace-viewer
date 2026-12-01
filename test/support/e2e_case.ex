defmodule TraceViewerWeb.E2ECase do
  @moduledoc """
  Browser tests (`mix test.e2e`): a real Chromium via Playwright, on the
  `trace_viewer_e2e` database, with the fixtures in `test/e2e_fixtures`.

  Each test runs in one sandboxed transaction that is rolled back afterwards, so the
  database is never changed. Tests start from empty tables (cleared inside that
  transaction) so leftovers from manual runs can't change the counts.
  """
  use ExUnit.CaseTemplate

  alias TraceViewer.{Imports, Repo, Traces}

  @fixtures Path.expand("../e2e_fixtures", __DIR__)

  using do
    quote do
      use PhoenixTest.Playwright.Case, async: false
      use TraceViewerWeb, :verified_routes

      import TraceViewerWeb.E2ECase

      @moduletag :e2e
    end
  end

  @doc "Empties every table, inside the test's transaction."
  def clear_tables do
    Repo.query!("""
    TRUNCATE categorisation_suggestions, categorisations, annotation_failure_modes,
      annotations, failure_modes, queue_items, queues, events, traces, sources CASCADE
    """)

    :ok
  end

  @doc "Adds the Claude Code and Eval runs sources, pointing at the E2E fixtures."
  def add_sources do
    {:ok, claude_code} =
      Traces.create_source(%{
        kind: :claude_code,
        name: "Claude Code",
        root_path: Path.join(@fixtures, "claude_code")
      })

    {:ok, eval_runs} =
      Traces.create_source(%{
        kind: :eval_runs,
        name: "Eval runs",
        root_path: Path.join(@fixtures, "eval_runs")
      })

    %{claude_code: claude_code, eval_runs: eval_runs}
  end

  @doc "Clears the tables, adds both sources and imports them."
  def import_fixtures do
    clear_tables()
    sources = add_sources()
    Imports.run(sources.claude_code)
    Imports.run(sources.eval_runs)
    sources
  end

  @doc "Visits a LiveView page and waits until it's connected (so hotkey hooks are live)."
  def visit_live(conn, path) do
    conn
    |> PhoenixTest.visit(path)
    |> PhoenixTest.assert_has("[data-phx-main].phx-connected")
  end

  @doc "Presses a page-level hotkey (on the body, so no text field has focus)."
  def key(conn, key), do: PhoenixTest.Playwright.press(conn, "body", key)
end
