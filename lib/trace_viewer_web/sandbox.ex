defmodule TraceViewerWeb.Sandbox do
  @moduledoc """
  Browser tests only: lets each LiveView process use the test's database transaction
  (the Ecto SQL sandbox), so a test sees what its browser does. Does nothing unless
  `config :trace_viewer, :sql_sandbox, true` (set in config/test.exs).
  """
  import Phoenix.LiveView

  def on_mount(:default, _params, _session, socket) do
    if Application.get_env(:trace_viewer, :sql_sandbox) && connected?(socket) do
      metadata = get_connect_info(socket, :user_agent)
      Phoenix.Ecto.SQL.Sandbox.allow(metadata, Ecto.Adapters.SQL.Sandbox)
    end

    {:cont, socket}
  end
end
