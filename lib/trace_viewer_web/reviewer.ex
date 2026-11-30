defmodule TraceViewerWeb.Reviewer do
  @moduledoc """
  Who is reviewing. There are no accounts: devs run the app on their own machine, so
  the name defaults to that machine's `git config user.name` (else `$USER`). A name
  chosen on the change page is kept in the browser session and wins. Annotations,
  status marks and badges are per name.

  If the app moves to a shared server, replace the default with real sign-in here.
  """
  use TraceViewerWeb, :verified_routes

  @max_length 40

  @doc "LiveView `on_mount`: assigns `:reviewer`, the session's name or the machine's."
  def on_mount(:default, _params, session, socket) do
    {:cont, Phoenix.Component.assign(socket, :reviewer, session["reviewer"] || default_name())}
  end

  @doc """
  The machine's name: `config :trace_viewer, :default_reviewer` if set (tests set it),
  otherwise looked up once from git or `$USER` and cached. Nil if there's none.
  """
  def default_name do
    case Application.get_env(:trace_viewer, :default_reviewer, :git) do
      :git -> cached_machine_name()
      name -> name
    end
  end

  defp cached_machine_name do
    key = {__MODULE__, :machine_name}

    case :persistent_term.get(key, :unset) do
      :unset ->
        name = pick_default(git_user_name(), System.get_env("USER"))
        :persistent_term.put(key, name)
        name

      name ->
        name
    end
  end

  defp git_user_name do
    System.cmd("git", ["config", "user.name"])
  rescue
    # git isn't installed
    ErlangError -> {"", 1}
  end

  @doc "Git's name if it gave a usable one, else the login name, else nil."
  def pick_default({git_output, exit_status}, login) do
    git = if exit_status == 0, do: git_output

    Enum.find_value([git, login], fn name ->
      case clean_name(name) do
        {:ok, name} -> name
        :error -> nil
      end
    end)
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
