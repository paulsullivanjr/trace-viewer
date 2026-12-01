defmodule TraceViewerWeb.E2E.PageHotkeysTest do
  use TraceViewerWeb.E2ECase

  alias TraceViewer.Reviews

  test "? shows the hotkeys on the Traces page, esc hides them", %{conn: conn} do
    %{claude_code: source} = import_fixtures()

    conn
    |> visit_live(~p"/traces?source=#{source.id}")
    |> refute_has("#hotkey-overlay")
    |> key("?")
    |> assert_has("#hotkey-overlay", text: "Add selected to a queue")
    |> key("Escape")
    |> refute_has("#hotkey-overlay")
  end

  test "Queues page: j/k pick a queue, enter opens it, ? shows the hotkeys", %{conn: conn} do
    clear_tables()
    {:ok, older} = Reviews.create_queue(%{name: "Older"})
    {:ok, newer} = Reviews.create_queue(%{name: "Newer"})

    conn
    |> visit_live(~p"/queues")
    |> key("?")
    |> assert_has("#hotkey-overlay", text: "Open")
    |> key("Escape")
    |> key("j")
    |> key("j")
    |> key("k")
    |> key("Enter")
    |> assert_path(first_listed_path(older, newer))
  end

  # The queue list shows the most recently updated first.
  defp first_listed_path(_older, newer), do: ~p"/queues/#{newer.id}"
end
