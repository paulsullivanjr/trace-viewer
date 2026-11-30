defmodule TraceViewerWeb.Layouts do
  @moduledoc """
  This module holds layouts and related functionality
  used by your application.
  """
  use TraceViewerWeb, :html

  # Embed all files in layouts/* within this module.
  # The default root.html.heex file contains the HTML
  # skeleton of your application, namely HTML headers
  # and other static content.
  embed_templates "layouts/*"

  @doc """
  Renders your app layout.

  This function is typically invoked from every template,
  and it often contains your application menu, sidebar,
  or similar.

  ## Examples

      <Layouts.app flash={@flash}>
        <h1>Content</h1>
      </Layouts.app>

  """
  attr :flash, :map, required: true, doc: "the map of flash messages"

  attr :reviewer, :string,
    default: nil,
    doc: "who is reviewing (nil only if no name could be found)"

  attr :return_to, :string, default: "/traces", doc: "where to come back to after changing name"
  attr :active, :atom, default: nil, doc: "the current section, highlighted in the top bar"

  slot :inner_block, required: true

  def app(assigns) do
    ~H"""
    <header class="bg-neutral text-neutral-content">
      <nav class="mx-auto flex max-w-screen-2xl items-center gap-6 px-4 py-3 sm:px-6">
        <.link navigate={~p"/traces"} class="text-lg font-semibold tracking-tight">
          Trace viewer
        </.link>
        <ul class="flex items-center gap-5 text-sm">
          <li :for={{label, section, path} <- nav_items()}>
            <.link
              :if={path}
              navigate={path}
              class={[
                "transition-colors hover:text-neutral-content",
                if(@active == section,
                  do: "font-medium text-neutral-content",
                  else: "text-neutral-content/60"
                )
              ]}
            >
              {label}
            </.link>
            <span :if={!path} class="cursor-default text-neutral-content/30" title="Coming soon">
              {label}
            </span>
          </li>
        </ul>
        <div class="ml-auto flex items-center gap-4 text-sm">
          <.link
            :if={@reviewer}
            id="reviewer-name"
            href={~p"/reviewer?#{[return_to: @return_to]}"}
            title="Annotations are saved under this name. Click to change it."
            class="flex items-center gap-1.5 text-neutral-content/60 transition-colors hover:text-neutral-content"
          >
            <.icon name="hero-user-circle" class="size-4" />{@reviewer}
          </.link>
          <.link
            :if={!@reviewer}
            id="set-reviewer"
            href={~p"/reviewer?#{[return_to: @return_to]}"}
            class="text-neutral-content/60 transition-colors hover:text-neutral-content"
          >
            Set your name
          </.link>
          <.theme_toggle />
        </div>
      </nav>
    </header>

    <main class="mx-auto max-w-screen-2xl px-4 py-6 sm:px-6">
      {render_slot(@inner_block)}
    </main>

    <.flash_group flash={@flash} />
    """
  end

  # {label, section, path}; a nil path is a section that isn't built yet.
  defp nav_items do
    [
      {"Home", :home, nil},
      {"Traces", :traces, ~p"/traces"},
      {"Queues", :queues, ~p"/queues"},
      {"Failure modes", :failure_modes, ~p"/failure-modes"},
      {"Import", :import, ~p"/import"}
    ]
  end

  @doc """
  Shows the flash group with standard titles and content.

  ## Examples

      <.flash_group flash={@flash} />
  """
  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :id, :string, default: "flash-group", doc: "the optional id of flash container"

  def flash_group(assigns) do
    ~H"""
    <div id={@id} aria-live="polite">
      <.flash kind={:info} flash={@flash} />
      <.flash kind={:error} flash={@flash} />

      <.flash
        id="client-error"
        kind={:error}
        title={gettext("We can't find the internet")}
        phx-disconnected={
          show(".phx-client-error #client-error")
          |> JS.remove_attribute("hidden", to: ".phx-client-error #client-error")
        }
        phx-connected={hide("#client-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>

      <.flash
        id="server-error"
        kind={:error}
        title={gettext("Something went wrong!")}
        phx-disconnected={
          show(".phx-server-error #server-error")
          |> JS.remove_attribute("hidden", to: ".phx-server-error #server-error")
        }
        phx-connected={hide("#server-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>
    </div>
    """
  end

  @doc """
  Provides dark vs light theme toggle based on themes defined in app.css.

  See <head> in root.html.heex which applies the theme before page load.
  """
  def theme_toggle(assigns) do
    ~H"""
    <div class="card relative flex flex-row items-center border-2 border-base-300 bg-base-300 rounded-full">
      <div class="absolute w-1/3 h-full rounded-full border-1 border-base-200 bg-base-100 brightness-200 left-0 [[data-theme=light]_&]:left-1/3 [[data-theme=dark]_&]:left-2/3 [[data-theme-source=system]_&]:!left-0 transition-[left]" />

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="system"
      >
        <.icon name="hero-computer-desktop-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="light"
      >
        <.icon name="hero-sun-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="dark"
      >
        <.icon name="hero-moon-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>
    </div>
    """
  end
end
