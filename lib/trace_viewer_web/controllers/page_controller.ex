defmodule TraceViewerWeb.PageController do
  use TraceViewerWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
