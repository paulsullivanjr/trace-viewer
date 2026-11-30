defmodule TraceViewerWeb.PageControllerTest do
  use TraceViewerWeb.ConnCase

  test "GET / goes to the Traces page until there is a Home screen", %{conn: conn} do
    assert redirected_to(get(conn, ~p"/")) == ~p"/traces"
  end
end
