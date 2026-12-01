defmodule TraceViewerWeb.E2E.OpenTraceTest do
  use TraceViewerWeb.E2ECase

  test "enter opens the highlighted trace, and Back returns to the filtered list",
       %{conn: conn} do
    %{claude_code: source} = import_fixtures()

    conn
    |> visit_live(~p"/traces?source=#{source.id}&project=shop")
    |> key("j")
    |> key("Enter")
    |> assert_has("#trace-title", text: "Show me the full log of the last test run")
    |> key("g")
    |> assert_has("#verdict-good[aria-pressed=true]")
    |> go_back()
    |> assert_has("#traces [data-trace]", count: 5)
  end

  defp go_back(conn), do: PhoenixTest.Playwright.evaluate(conn, "history.back()")
end
