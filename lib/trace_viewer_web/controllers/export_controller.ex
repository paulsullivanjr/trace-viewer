defmodule TraceViewerWeb.ExportController do
  @moduledoc """
  File downloads. Each takes the Traces page's URL params (`Filters.parse/1`), so an
  export link carries the page's current filters. Annotations are the session's
  reviewer's, as on every page.
  """
  use TraceViewerWeb, :controller

  alias TraceViewer.Exports
  alias TraceViewer.Traces.Filters
  alias TraceViewerWeb.Reviewer

  def annotations(conn, params) do
    data = Exports.annotations_csv(Filters.parse(params), reviewer(conn))
    download(conn, data, "annotations", "csv", "text/csv")
  end

  def failure_modes(conn, params) do
    data = Exports.failure_modes_csv(Filters.parse(params), reviewer(conn))
    download(conn, data, "failure-modes", "csv", "text/csv")
  end

  def traces(conn, params) do
    opts = [messages: params["messages"] == "1"]
    data = Exports.traces_jsonl(Filters.parse(params), reviewer(conn), opts)
    download(conn, data, "traces", "jsonl", "application/jsonl")
  end

  defp reviewer(conn), do: get_session(conn, "reviewer") || Reviewer.default_name()

  defp download(conn, data, name, ext, content_type) do
    send_download(conn, {:binary, data},
      filename: "#{name}-#{Date.utc_today()}.#{ext}",
      content_type: content_type,
      charset: "utf-8"
    )
  end
end
