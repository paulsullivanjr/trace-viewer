defmodule TraceViewerWeb.Reviewer do
  @moduledoc """
  Who is reviewing. There are no accounts: each person sets their name once and it is
  kept in their browser session. Annotations, status marks and badges are per name.
  """
  use TraceViewerWeb, :verified_routes

  @max_length 40

  @doc "LiveView `on_mount`: assigns `:reviewer` (nil until a name is set)."
  def on_mount(:default, _params, session, socket) do
    {:cont, Phoenix.Component.assign(socket, :reviewer, session["reviewer"])}
  end

  @doc "Trims the name; refuses blank names and names over #{@max_length} characters."
  def clean_name(name) when is_binary(name) do
    name = String.trim(name)
    if name != "" and String.length(name) <= @max_length, do: {:ok, name}, else: :error
  end

  def clean_name(_), do: :error

  @doc "Only local paths (`/...`), so the form can't be used to redirect off the site."
  def safe_return_to("/" <> rest = path) do
    if String.starts_with?(rest, ["/", "\\"]), do: ~p"/traces", else: path
  end

  def safe_return_to(_), do: ~p"/traces"
end
