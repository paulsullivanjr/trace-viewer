defmodule TraceViewerWeb.E2E.SmokeTest do
  use TraceViewerWeb.E2ECase

  test "the traces page lists the imported fixtures", %{conn: conn} do
    %{claude_code: source} = import_fixtures()

    conn
    |> visit_live(~p"/traces?source=#{source.id}")
    |> assert_has("#traces [data-trace]", count: 28)
  end
end
