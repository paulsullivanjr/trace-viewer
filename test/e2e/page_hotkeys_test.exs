defmodule TraceViewerWeb.E2E.PageHotkeysTest do
  use TraceViewerWeb.E2ECase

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
end
