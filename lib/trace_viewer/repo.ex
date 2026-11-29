defmodule TraceViewer.Repo do
  use Ecto.Repo,
    otp_app: :trace_viewer,
    adapter: Ecto.Adapters.Postgres
end
