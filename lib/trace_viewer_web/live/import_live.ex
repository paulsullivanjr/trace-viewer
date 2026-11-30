defmodule TraceViewerWeb.ImportLive do
  @moduledoc """
  The Import page: each source with its root folder and last import time, and an
  "Import now" button. Imports run in the background (`TraceViewer.Imports`); this
  page follows their progress over PubSub.
  """
  use TraceViewerWeb, :live_view

  alias TraceViewer.{Imports, Traces}
  alias TraceViewerWeb.Format

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Imports.subscribe()
    Imports.ensure_configured_sources()
    sources = Traces.list_sources()

    # Imports started elsewhere (or before a reload) show as running; their counts
    # appear with the next progress message.
    runs = for s <- sources, Imports.running?(s.id), into: %{}, do: {s.id, {:running, nil}}

    {:ok, assign(socket, page_title: "Import", sources: sources, runs: runs)}
  end

  @impl true
  def handle_event("import", %{"id" => id}, socket) do
    source = Enum.find(socket.assigns.sources, &(to_string(&1.id) == id))

    case source && Imports.start(source) do
      :ok ->
        {:noreply, update(socket, :runs, &Map.put(&1, source.id, {:running, nil}))}

      {:error, :already_running} ->
        {:noreply, put_flash(socket, :error, "#{source.name} is already importing.")}

      nil ->
        {:noreply, socket}
    end
  end

  @impl true
  def handle_info({:import_progress, id, progress}, socket),
    do: {:noreply, update(socket, :runs, &Map.put(&1, id, {:running, progress}))}

  def handle_info({:import_finished, id, result}, socket) do
    {:noreply,
     socket
     |> update(:runs, &Map.put(&1, id, {:done, result}))
     |> assign(sources: Traces.list_sources())}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} reviewer={@reviewer} return_to={~p"/import"} active={:import}>
      <div class="mx-auto max-w-4xl">
        <h1 class="mb-1 text-lg font-semibold">Import</h1>
        <p class="mb-4 text-sm text-base-content/60">
          Folders are only read. Re-importing updates traces in place and never touches
          annotations or queues.
        </p>

        <p
          :if={@sources == []}
          id="no-sources"
          class="rounded-box border border-dashed border-base-300 px-4 py-6 text-center text-sm text-base-content/60"
        >
          No sources are enabled. Turn them on with their root folders in
          <code class="font-mono">config/local.exs</code>
          (see <code class="font-mono">docs/eval_run_format.md</code>).
        </p>

        <div class="space-y-3">
          <.source_card
            :for={source <- @sources}
            source={source}
            run={Map.get(@runs, source.id)}
          />
        </div>
      </div>
    </Layouts.app>
    """
  end

  attr :source, :map, required: true
  attr :run, :any, default: nil

  defp source_card(assigns) do
    ~H"""
    <div
      id={"source-#{@source.id}"}
      class="rounded-box border border-base-300 bg-base-100 px-4 py-3 transition hover:border-base-content/20"
    >
      <div class="flex items-start gap-4">
        <div class="min-w-0 flex-1">
          <h2 class="font-medium">{@source.name}</h2>
          <p
            id={"source-#{@source.id}-root"}
            class="mt-0.5 truncate font-mono text-xs text-base-content/60"
            title={@source.root_path}
          >
            {@source.root_path}
          </p>
          <p class="mt-1 text-xs text-base-content/60">
            Last import:
            <span id={"source-#{@source.id}-last"}>
              {Format.local_time(@source.last_imported_at) || "Never"}
            </span>
          </p>
        </div>
        <button
          type="button"
          id={"import-#{@source.id}"}
          phx-click="import"
          phx-value-id={@source.id}
          disabled={running?(@run)}
          class="flex shrink-0 cursor-pointer items-center gap-1.5 rounded-field bg-primary px-3 py-1.5 text-sm font-medium text-primary-content transition hover:brightness-110 disabled:cursor-not-allowed disabled:opacity-50"
        >
          <.icon
            name="hero-arrow-path"
            class={["size-4", running?(@run) && "motion-safe:animate-spin"]}
          /> Import now
        </button>
      </div>

      <div
        :if={running?(@run)}
        id={"import-progress-#{@source.id}"}
        class="mt-3 text-sm text-base-content/70"
      >
        <%= case @run do %>
          <% {:running, nil} -> %>
            Importing…
          <% {:running, p} -> %>
            <div class="flex items-center justify-between">
              <span>Importing… {p.done} / {p.total}</span>
              <.counts counts={p} />
            </div>
            <div class="mt-1.5 h-1.5 overflow-hidden rounded-full bg-base-200">
              <div
                class="h-full bg-primary transition-all"
                style={"width: #{percent(p)}%"}
              />
            </div>
        <% end %>
      </div>

      <div :if={done?(@run)} id={"import-result-#{@source.id}"} class="mt-3 text-sm">
        <div class="flex items-center gap-2">
          <.icon name="hero-check-circle" class="size-4 text-success" />
          <span>Import finished</span>
          <.counts counts={elem(@run, 1)} />
        </div>
        <ul
          :if={elem(@run, 1).failures != []}
          id={"import-failures-#{@source.id}"}
          class="mt-2 space-y-0.5 font-mono text-xs text-error"
        >
          <li :for={{path, message} <- elem(@run, 1).failures}>{path}: {message}</li>
        </ul>
      </div>
    </div>
    """
  end

  attr :counts, :map, required: true

  defp counts(assigns) do
    ~H"""
    <span class="ml-auto flex flex-wrap gap-3 text-xs text-base-content/60">
      <span>{@counts.new} new</span>
      <span>{@counts.changed} changed</span>
      <span>{@counts.unchanged} unchanged</span>
      <span :if={@counts.skipped > 0}>{@counts.skipped} skipped</span>
      <span :if={@counts.failed > 0} class="text-error">{@counts.failed} failed</span>
    </span>
    """
  end

  defp running?({:running, _}), do: true
  defp running?(_), do: false

  defp done?({:done, _}), do: true
  defp done?(_), do: false

  defp percent(%{total: 0}), do: 100
  defp percent(%{done: done, total: total}), do: round(done * 100 / total)
end
