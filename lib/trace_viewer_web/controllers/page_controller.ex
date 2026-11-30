defmodule TraceViewerWeb.PageController do
  use TraceViewerWeb, :controller

  # There is no Home screen yet; the Traces page is the start.
  def home(conn, _params), do: redirect(conn, to: ~p"/traces")
end
