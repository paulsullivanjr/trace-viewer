defmodule TraceViewerWeb.TracesLive do
  @moduledoc """
  The Traces page: pick a source (required), filter, search and sort. Every filter is
  in the URL. The list is a stream; the next page loads at the bottom of the scroll.

  Select traces (checkboxes, "Select all" = every match) and add them to a queue.
  Hotkeys: j/k move, space select, enter open, q add to queue, / search, esc leave search / close.

  "Import new sessions" re-imports the chosen source in the background
  (`TraceViewer.Imports`) and reloads the list when it finishes.
  """
  use TraceViewerWeb, :live_view

  alias TraceViewer.{Imports, Reviews, Stats, Traces}
  alias TraceViewer.Traces.Filters

  @sorts [
    {"Newest", "newest"},
    {"Oldest", "oldest"},
    {"Longest", "longest"},
    {"Most expensive", "costliest"}
  ]

  @flags [
    correction: {"hero-exclamation-triangle", "Possible correction"},
    tool_error: {"hero-x-circle", "Tool error"},
    blocked: {"hero-no-symbol", "Blocked command"},
    truncated: {"hero-scissors", "Truncated"},
    hit_step_limit: {"hero-stop-circle", "Hit step limit"}
  ]

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Imports.subscribe()

    {:ok,
     socket
     |> assign(
       page_title: "Traces",
       sources: Traces.list_sources(),
       sorts: @sorts,
       flag_info: @flags,
       selected: MapSet.new(),
       queue_panel: false,
       queues: [],
       queue_form: to_form(Reviews.change_queue(), as: :new_queue),
       loaded: 0
     )
     |> stream(:traces, [])}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    filters = Filters.parse(params)
    source = Enum.find(socket.assigns.sources, &(&1.id == filters.source))
    # With no source yet, keep only the click-through filters from the Queues page.
    filters =
      if source, do: filters, else: %Filters{mode: filters.mode, queue: filters.queue}

    socket =
      assign(socket,
        filters: filters,
        source: source,
        return_to: traces_path(filters),
        scope_chips: scope_chips(filters),
        form: to_form(form_params(filters), as: :filters),
        # A new filter means a new list: drop a selection you can no longer see.
        selected: MapSet.new(),
        queue_panel: false,
        # nil, :started, or the latest %{done: _, total: _} progress
        importing: if(source && Imports.running?(source.id), do: :started)
      )

    {:noreply, if(source, do: load(socket), else: assign(socket, stats: nil, cursor: nil))}
  end

  defp load(socket) do
    %{filters: filters, reviewer: reviewer, source: source} = socket.assigns
    {traces, cursor} = Traces.list_traces(filters, reviewer)

    socket
    |> assign(
      cursor: cursor,
      loaded: length(traces),
      stats: Traces.trace_stats(filters, reviewer),
      projects: Traces.list_projects(source.id),
      conditions: Traces.list_conditions(source.id)
    )
    |> stream(:traces, traces, reset: true)
  end

  # Re-renders the cards already on screen (same count), so their checkboxes match
  # the selection after "Select all" or after adding to a queue.
  defp reload_loaded(socket) do
    %{filters: filters, reviewer: reviewer, loaded: loaded} = socket.assigns
    {traces, cursor} = Traces.list_traces(filters, reviewer, limit: max(loaded, 50))

    socket
    |> assign(cursor: cursor, loaded: length(traces))
    |> stream(:traces, traces, reset: true)
  end

  @impl true
  def handle_event("load_more", _params, %{assigns: %{cursor: nil}} = socket),
    do: {:noreply, socket}

  def handle_event("load_more", _params, socket) do
    %{filters: filters, reviewer: reviewer, cursor: cursor} = socket.assigns
    {traces, cursor} = Traces.list_traces(filters, reviewer, cursor: cursor)

    {:noreply,
     socket
     |> assign(cursor: cursor, loaded: socket.assigns.loaded + length(traces))
     |> stream(:traces, traces)}
  end

  def handle_event("toggle_select", %{"id" => id}, socket) do
    id = String.to_integer(id)
    selected = socket.assigns.selected

    selected =
      if MapSet.member?(selected, id),
        do: MapSet.delete(selected, id),
        else: MapSet.put(selected, id)

    {:noreply, assign(socket, :selected, selected)}
  end

  # "Select all" means every trace matching the filters, not only the loaded cards.
  # Pressed again with everything selected, it clears.
  def handle_event("select_all", _params, socket) do
    %{filters: filters, reviewer: reviewer, selected: selected, stats: stats} = socket.assigns

    selected =
      if all_selected?(selected, stats),
        do: MapSet.new(),
        else: MapSet.new(Traces.list_trace_ids(filters, reviewer))

    {:noreply, socket |> assign(:selected, selected) |> reload_loaded()}
  end

  def handle_event("open_queue_panel", _params, socket) do
    if socket.assigns.source && MapSet.size(socket.assigns.selected) > 0 do
      {:noreply,
       assign(socket,
         queue_panel: true,
         queues: Reviews.list_queues(socket.assigns.source.id),
         queue_form: to_form(Reviews.change_queue(), as: :new_queue)
       )}
    else
      {:noreply, socket}
    end
  end

  def handle_event("close_queue_panel", _params, socket),
    do: {:noreply, assign(socket, :queue_panel, false)}

  def handle_event("add_to_queue", %{"queue" => id}, socket) do
    # Only a queue the picker offers (this source, or no source).
    case Enum.find(Reviews.list_queues(socket.assigns.source.id), &(to_string(&1.id) == id)) do
      nil -> {:noreply, put_flash(socket, :error, "That queue isn't available for this source.")}
      queue -> {:noreply, add_selected(socket, queue)}
    end
  end

  def handle_event("create_queue", %{"new_queue" => %{"name" => name}}, socket) do
    case Reviews.create_queue(%{name: name, source_id: socket.assigns.source.id}) do
      {:ok, queue} ->
        {:noreply, add_selected(socket, queue)}

      {:error, changeset} ->
        {:noreply, assign(socket, :queue_form, to_form(changeset, as: :new_queue))}
    end
  end

  def handle_event("search", %{"q" => q}, socket), do: {:noreply, patch(socket, %{"q" => q})}

  # Filter buttons are events, not prebuilt links: events reach the server in order, so a
  # click always applies on top of the latest state (including a search still being typed).
  def handle_event("toggle", %{"key" => "flags", "choice" => flag}, socket) do
    flags =
      String.split(Filters.to_params(socket.assigns.filters)["flags"] || "", ",", trim: true)

    flags = if flag in flags, do: List.delete(flags, flag), else: flags ++ [flag]
    {:noreply, patch(socket, %{"flags" => Enum.join(flags, ",")})}
  end

  def handle_event("toggle", %{"key" => key, "choice" => value}, socket)
      when key in ["status", "dates"] do
    current = Filters.to_params(socket.assigns.filters)[key]
    changes = %{key => if(current == value, do: nil, else: value)}

    changes =
      if key == "dates", do: Map.merge(changes, %{"from" => nil, "to" => nil}), else: changes

    {:noreply, patch(socket, changes)}
  end

  def handle_event("clear", %{"key" => key}, socket)
      when key in ["mode", "queue", "whose", "model"],
      do: {:noreply, patch(socket, %{key => nil})}

  def handle_event("filter", %{"filters" => changes}, socket) do
    {:noreply, patch(socket, Map.take(changes, ~w(project condition sort from to)))}
  end

  def handle_event("import_new", _params, %{assigns: %{source: source}} = socket)
      when not is_nil(source) do
    socket =
      case Imports.start(source) do
        :ok ->
          socket

        {:error, :already_running} ->
          put_flash(socket, :info, "#{source.name} is already importing.")
      end

    {:noreply, assign(socket, importing: :started)}
  end

  @impl true
  def handle_info({:import_progress, id, progress}, %{assigns: %{source: %{id: id}}} = socket),
    do: {:noreply, assign(socket, importing: progress)}

  def handle_info({:import_finished, id, result}, %{assigns: %{source: %{id: id}}} = socket) do
    {:noreply,
     socket
     |> assign(importing: nil)
     |> put_flash(:info, imported_message(result))
     |> load()}
  end

  # Imports of other sources (or with no source picked) don't concern this page.
  def handle_info({event, _id, _payload}, socket)
      when event in [:import_progress, :import_finished],
      do: {:noreply, socket}

  defp imported_message(r) do
    failed = if r.failed > 0, do: ", #{r.failed} failed (see Import)", else: ""
    "Import finished: #{r.new} new, #{r.changed} changed, #{r.unchanged} unchanged#{failed}"
  end

  # Adds the selection in list order, so the queue reads like the list you picked from.
  defp add_selected(socket, queue) do
    %{filters: filters, reviewer: reviewer, selected: selected} = socket.assigns
    ids = filters |> Traces.list_trace_ids(reviewer) |> Enum.filter(&MapSet.member?(selected, &1))
    {:ok, added} = Reviews.add_traces_to_queue(queue, ids)

    socket
    |> put_flash(:info, added_message(added, length(ids) - added, queue.name))
    |> assign(selected: MapSet.new(), queue_panel: false)
    |> reload_loaded()
  end

  defp added_message(added, skipped, name) do
    already =
      case skipped do
        0 -> ""
        1 -> " (1 was already in it)"
        n -> " (#{n} were already in it)"
      end

    "Added #{added} #{if added == 1, do: "trace", else: "traces"} to #{name}#{already}"
  end

  defp all_selected?(selected, stats),
    do: stats.total > 0 and MapSet.size(selected) == stats.total

  # Merge changed params into the current filters and normalise them through Filters,
  # so blanks and defaults never end up in the URL.
  defp patch(socket, changes) do
    params = socket.assigns.filters |> Filters.to_params() |> Map.merge(changes)
    params = Map.reject(params, fn {_key, value} -> is_nil(value) end)
    push_patch(socket, to: params |> Filters.parse() |> traces_path())
  end

  defp traces_path(%Filters{} = filters), do: ~p"/traces?#{Filters.to_params(filters)}"

  # Labels for the filters set by click-through from the Queues and Failure modes pages.
  defp scope_chips(%Filters{mode: mode, queue: queue, whose: whose, model: model}) do
    mode_label =
      case mode do
        nil -> nil
        :none -> "Bad, no failure mode yet"
        id -> "Failure mode: #{name_or_id(Reviews.get_failure_mode(id), id)}"
      end

    queue_label = queue && "Queue: #{name_or_id(Reviews.get_queue(queue), queue)}"
    whose_label = whose && "Whose: #{whose}"
    model_label = model && "Model: #{model}"

    for {key, label} <- [
          mode: mode_label,
          queue: queue_label,
          whose: whose_label,
          model: model_label
        ],
        label,
        do: {key, label}
  end

  defp name_or_id(nil, id), do: "##{id}"
  defp name_or_id(%{name: name}, _id), do: name

  defp form_params(filters) do
    %{
      "project" => filters.project || "",
      "condition" => filters.condition || "",
      "sort" => Atom.to_string(filters.sort),
      "from" => filters.from && Date.to_iso8601(filters.from),
      "to" => filters.to && Date.to_iso8601(filters.to)
    }
  end

  defp hotkeys do
    [
      {"j / k", "Next / previous trace"},
      {"space", "Select / deselect"},
      {"enter", "Open"},
      {"q", "Add selected to a queue"},
      {"/", "Search"},
      {"esc", "Leave search, close panels"},
      {"?", "This list"}
    ]
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} reviewer={@reviewer} return_to={@return_to} active={:traces}>
      <div class="grid gap-6 lg:grid-cols-[minmax(0,1fr)_17rem]">
        <section id="traces-page" phx-hook=".TraceHotkeys" class="min-w-0">
          <%= if @source do %>
            <div class="mb-4 flex flex-wrap items-center gap-3">
              <.form
                for={%{}}
                as={:search}
                id="trace-search"
                phx-change="search"
                phx-submit="search"
                class="min-w-64 flex-1"
              >
                <label class="relative block">
                  <.icon
                    name="hero-magnifying-glass"
                    class="pointer-events-none absolute top-1/2 left-3 size-4 -translate-y-1/2 text-base-content/40"
                  />
                  <input
                    type="search"
                    name="q"
                    value={@filters.q}
                    placeholder="Search titles, notes and messages"
                    phx-debounce="300"
                    autocomplete="off"
                    class="w-full rounded-field border border-base-300 bg-base-100 py-2 pr-3 pl-9 text-sm transition focus:border-primary focus:outline-none"
                  />
                </label>
              </.form>
              <div id="trace-badges" class="flex flex-wrap items-center gap-2 text-xs font-medium">
                <span
                  :if={good_rate(@stats)}
                  id="badge-good-rate"
                  class="rounded-full bg-success/15 px-2.5 py-1 text-success"
                >
                  {good_rate(@stats)}
                </span>
                <span
                  id="badge-total"
                  class="rounded-full bg-base-200 px-2.5 py-1 text-base-content/70"
                >
                  {@stats.total} traces
                </span>
                <span
                  id="badge-annotated"
                  class="rounded-full bg-base-200 px-2.5 py-1 text-base-content/70"
                >
                  {@stats.annotated} annotated
                </span>
              </div>
            </div>

            <div class="mb-2 flex items-center gap-3 px-1 text-sm">
              <label class="flex cursor-pointer items-center gap-2">
                <input
                  type="checkbox"
                  id="select-all"
                  phx-click="select_all"
                  checked={all_selected?(@selected, @stats)}
                  class="size-4 cursor-pointer accent-primary"
                /> Select all
              </label>
              <span id="selected-count" class="text-base-content/60">
                {if MapSet.size(@selected) > 0, do: "#{MapSet.size(@selected)} selected", else: ""}
              </span>
              <span class="ml-auto hidden text-xs text-base-content/50 md:inline">
                <kbd>j</kbd>/<kbd>k</kbd>
                move · <kbd>space</kbd>
                select · <kbd>enter</kbd>
                open · <kbd>q</kbd>
                add to queue · <kbd>/</kbd>
                search
              </span>
            </div>

            <div
              id="traces"
              phx-update="stream"
              phx-viewport-bottom={@cursor && "load_more"}
              class="space-y-2"
            >
              <div
                id="no-matching-traces"
                class="hidden rounded-box border border-dashed border-base-300 p-10 text-center text-sm text-base-content/60 only:block"
              >
                No traces match these filters.
              </div>
              <div
                :for={{id, trace} <- @streams.traces}
                id={id}
                data-trace
                class="group flex items-center gap-4 rounded-box border border-base-300 bg-base-100 px-4 py-3 transition hover:border-base-content/20 hover:shadow-sm data-current:border-primary data-current:ring-2 data-current:ring-primary/30"
              >
                <input
                  type="checkbox"
                  id={"select-#{trace.id}"}
                  phx-click="toggle_select"
                  phx-value-id={trace.id}
                  checked={MapSet.member?(@selected, trace.id)}
                  aria-label="Select this trace"
                  class="size-4 shrink-0 cursor-pointer accent-primary"
                />
                <div class="min-w-0 flex-1">
                  <.link
                    navigate={~p"/traces/#{trace.id}"}
                    data-open
                    class="block truncate font-medium hover:underline"
                    title={trace.title}
                  >
                    {trace.title || "(untitled)"}
                  </.link>
                  <p class="mt-0.5 flex flex-wrap items-center gap-x-2 text-sm text-base-content/60">
                    <span :for={part <- card_details(trace)}>{part}</span>
                    <span
                      :for={flag <- trace.flags}
                      data-flag={flag}
                      title={elem(@flag_info[flag], 1)}
                    >
                      <.icon name={elem(@flag_info[flag], 0)} class={["size-4", flag_color(flag)]} />
                    </span>
                  </p>
                </div>
                <.status_mark verdict={trace.verdict} />
              </div>
            </div>
            <p :if={@cursor} class="py-4 text-center text-xs text-base-content/50">Loading more…</p>
          <% else %>
            <div
              id="choose-source"
              class="rounded-box border border-dashed border-base-300 p-12 text-center"
            >
              <.icon name="hero-arrow-right" class="size-6 text-base-content/40" />
              <p class="mt-2 font-medium">Choose a source</p>
              <p :if={@sources != []} class="mt-1 text-sm text-base-content/60">
                Pick the kind of trace to review on the right. Lists never mix sources.
              </p>
              <p :if={@sources == []} class="mt-1 text-sm text-base-content/60">
                Nothing imported yet. Run
                <code class="rounded bg-base-200 px-1">mix traces.import</code>
                first.
              </p>
            </div>
          <% end %>
        </section>

        <aside id="filters-panel" class="space-y-5 lg:sticky lg:top-6 lg:self-start">
          <div :if={@source}>
            <button
              type="button"
              id="open-add-to-queue"
              phx-click="open_queue_panel"
              disabled={MapSet.size(@selected) == 0}
              class="flex w-full cursor-pointer items-center justify-center gap-2 rounded-field bg-primary px-3 py-2 text-sm font-medium text-primary-content transition hover:brightness-110 disabled:cursor-not-allowed disabled:opacity-40"
            >
              <.icon name="hero-queue-list" class="size-4" /> Add to queue
            </button>
            <.queue_panel
              :if={@queue_panel}
              count={MapSet.size(@selected)}
              queues={@queues}
              form={@queue_form}
            />
          </div>

          <div>
            <h2 class="mb-1 text-sm font-semibold">Source</h2>
            <p :if={!@source} class="mb-2 text-xs text-base-content/60">
              Required: pick one to load traces.
            </p>
            <div class="space-y-1.5">
              <.link
                :for={source <- @sources}
                id={"source-#{source.id}"}
                patch={
                  traces_path(%Filters{source: source.id, mode: @filters.mode, queue: @filters.queue})
                }
                class={[
                  "flex items-center justify-center gap-2 rounded-field border px-3 py-2 text-sm transition",
                  if(@source && @source.id == source.id,
                    do: "border-neutral bg-neutral text-neutral-content",
                    else: "border-base-300 hover:border-base-content/30 hover:bg-base-200"
                  )
                ]}
              >
                <.icon name={source_icon(source.kind)} class="size-4" /> {source.name}
              </.link>
            </div>
            <button
              :if={@source}
              type="button"
              id="import-new-sessions"
              phx-click="import_new"
              disabled={@importing != nil}
              class="mt-1.5 flex w-full cursor-pointer items-center justify-center gap-2 rounded-field border border-base-300 px-3 py-1.5 text-xs text-base-content/70 transition hover:border-base-content/30 hover:bg-base-200 disabled:cursor-not-allowed disabled:opacity-60"
            >
              <.icon
                name="hero-arrow-path"
                class={["size-3.5", @importing && "motion-safe:animate-spin"]}
              />
              <%= case @importing do %>
                <% nil -> %>
                  Import new sessions
                <% %{done: done, total: total} -> %>
                  Importing… {done} / {total}
                <% _ -> %>
                  Importing…
              <% end %>
            </button>
          </div>

          <div :if={@scope_chips != []} id="scope-chips" class="space-y-1.5">
            <div
              :for={{key, label} <- @scope_chips}
              id={"scope-#{key}"}
              class="flex items-center gap-2 rounded-field border border-base-300 bg-base-200/60 px-3 py-1.5 text-sm"
            >
              <span class="truncate">{label}</span>
              <button
                type="button"
                id={"clear-#{key}"}
                phx-click="clear"
                phx-value-key={key}
                aria-label={"Clear #{key} filter"}
                class="ml-auto cursor-pointer rounded text-base-content/50 transition hover:text-base-content"
              >
                <.icon name="hero-x-mark" class="size-4" />
              </button>
            </div>
          </div>

          <div :if={@source} class="space-y-5">
            <div>
              <h2 class="mb-2 text-sm font-semibold">Filters</h2>
              <div class="grid grid-cols-2 gap-1.5">
                <.filter_link
                  id="status-annotated"
                  key="status"
                  value="annotated"
                  active={@filters.status == :annotated}
                  class="col-span-2"
                >
                  Annotated
                </.filter_link>
                <.filter_link
                  id="status-unannotated"
                  key="status"
                  value="unannotated"
                  active={@filters.status == :unannotated}
                  class="col-span-2"
                >
                  Not yet annotated
                </.filter_link>
                <.filter_link
                  id="status-good"
                  key="status"
                  value="good"
                  active={@filters.status == :good}
                  tone="good"
                >
                  Good
                </.filter_link>
                <.filter_link
                  id="status-bad"
                  key="status"
                  value="bad"
                  active={@filters.status == :bad}
                  tone="bad"
                >
                  Bad
                </.filter_link>
              </div>
            </div>

            <div>
              <h3 class="mb-1.5 text-xs font-medium text-base-content/70">Dates</h3>
              <div class="grid grid-cols-3 gap-1.5">
                <.filter_link id="dates-7d" key="dates" value="7d" active={@filters.dates == :d7}>7d</.filter_link>
                <.filter_link id="dates-30d" key="dates" value="30d" active={@filters.dates == :d30}>30d</.filter_link>
                <.filter_link
                  id="dates-custom"
                  key="dates"
                  value="custom"
                  active={@filters.dates == :custom}
                >Custom</.filter_link>
              </div>
            </div>

            <div>
              <h3 class="mb-1.5 text-xs font-medium text-base-content/70">Flags (all must match)</h3>
              <div class="flex flex-wrap gap-1.5">
                <button
                  :for={{flag, {icon, label}} <- @flag_info}
                  type="button"
                  id={"flag-#{flag}"}
                  phx-click="toggle"
                  phx-value-key="flags"
                  phx-value-choice={flag}
                  title={label}
                  aria-pressed={to_string(flag in @filters.flags)}
                  class={[
                    "flex size-9 cursor-pointer items-center justify-center rounded-field border transition",
                    if(flag in @filters.flags,
                      do: "border-warning bg-warning/15",
                      else: "border-base-300 hover:bg-base-200"
                    )
                  ]}
                >
                  <.icon name={icon} class={["size-4", flag_color(flag)]} />
                </button>
              </div>
            </div>

            <.form for={@form} id="filter-form" phx-change="filter" class="space-y-1">
              <.input
                field={@form[:project]}
                type="select"
                label="Project"
                prompt="All projects"
                options={@projects}
              />
              <.input
                :if={@conditions != []}
                field={@form[:condition]}
                type="select"
                label="Condition"
                prompt="All conditions"
                options={@conditions}
              />
              <div :if={@filters.dates == :custom} class="grid grid-cols-2 gap-2">
                <.input field={@form[:from]} type="date" label="From" />
                <.input field={@form[:to]} type="date" label="To" />
              </div>
              <.input field={@form[:sort]} type="select" label="Sort" options={@sorts} />
            </.form>

            <.link
              id="reset-filters"
              patch={~p"/traces?#{%{"source" => @source.id}}"}
              class="block rounded-field bg-primary px-3 py-2 text-center text-sm font-medium text-primary-content transition hover:brightness-110"
            >
              Reset
            </.link>
          </div>
          <.export_menu :if={@source} filters={@filters} />
        </aside>
      </div>

      <TraceViewerWeb.Hotkeys.overlay keys={hotkeys()} />
    </Layouts.app>

    <script :type={Phoenix.LiveView.ColocatedHook} name=".TraceHotkeys">
      // j/k move a highlight, space selects it, enter opens it, q opens Add to queue, / focuses search,
      // esc leaves the search box and closes the panel. Ignored while typing (except esc).
      export default {
        mounted() {
          this.onKey = (e) => {
            const t = e.target
            const typing = t.matches("input:not([type=checkbox]), textarea, select") || t.isContentEditable
            const overlay = document.getElementById("hotkey-overlay")
            if (e.key === "Escape") {
              if (typing) t.blur()
              this.js().hide(overlay)
              this.pushEvent("close_queue_panel", {})
              return
            }
            if (typing || e.metaKey || e.ctrlKey || e.altKey) return
            if (e.key === " " && t.matches("input[type=checkbox]")) return

            const cards = [...this.el.querySelectorAll("#traces > [data-trace]")]
            const current = cards.findIndex((c) => c.hasAttribute("data-current"))

            if (e.key === "j" || e.key === "k") {
              if (cards.length === 0) return
              const next = Math.max(0, Math.min(cards.length - 1, current + (e.key === "j" ? 1 : -1)))
              cards.forEach((c, i) => c.toggleAttribute("data-current", i === next))
              cards[next].scrollIntoView({ block: "nearest" })
            } else if (e.key === " " && current >= 0) {
              cards[current].querySelector("input[type=checkbox]").click()
            } else if (e.key === "Enter" && current >= 0) {
              cards[current].querySelector("a[data-open]").click()
            } else if (e.key === "q") {
              this.pushEvent("open_queue_panel", {})
            } else if (e.key === "/") {
              this.el.querySelector("#trace-search input")?.focus()
            } else if (e.key === "?") {
              this.js().toggle(overlay, { display: "flex" })
            } else {
              return
            }
            e.preventDefault()
          }
          window.addEventListener("keydown", this.onKey)
        },
        destroyed() {
          window.removeEventListener("keydown", this.onKey)
        }
      }
    </script>
    """
  end

  attr :count, :integer, required: true
  attr :queues, :list, required: true
  attr :form, Phoenix.HTML.Form, required: true

  defp queue_panel(assigns) do
    ~H"""
    <div
      id="add-to-queue"
      class="mt-2 rounded-box border border-base-300 bg-base-100 p-3 shadow-lg"
    >
      <div class="mb-2 flex items-center justify-between">
        <p class="text-sm font-medium">
          Add {@count} {if @count == 1, do: "trace", else: "traces"} to…
        </p>
        <button
          type="button"
          id="close-add-to-queue"
          phx-click="close_queue_panel"
          aria-label="Close"
          class="cursor-pointer rounded p-0.5 text-base-content/50 transition hover:bg-base-200 hover:text-base-content"
        >
          <.icon name="hero-x-mark" class="size-4" />
        </button>
      </div>
      <div :if={@queues != []} class="mb-3 max-h-56 space-y-1 overflow-y-auto">
        <button
          :for={queue <- @queues}
          type="button"
          id={"add-to-queue-#{queue.id}"}
          phx-click="add_to_queue"
          phx-value-queue={queue.id}
          class="block w-full cursor-pointer truncate rounded-field px-2 py-1.5 text-left text-sm transition hover:bg-base-200"
        >
          {queue.name}
        </button>
      </div>
      <.form for={@form} id="new-queue-form" phx-submit="create_queue">
        <.input field={@form[:name]} type="text" placeholder="New queue name" autocomplete="off" />
        <button
          type="submit"
          class="w-full cursor-pointer rounded-field border border-base-300 px-3 py-1.5 text-sm transition hover:bg-base-200"
        >
          Create queue and add
        </button>
      </.form>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :key, :string, required: true
  attr :value, :string, required: true
  attr :active, :boolean, default: false
  attr :tone, :string, default: nil
  attr :class, :any, default: nil
  slot :inner_block, required: true

  defp filter_link(assigns) do
    ~H"""
    <button
      type="button"
      id={@id}
      phx-click="toggle"
      phx-value-key={@key}
      phx-value-choice={@value}
      aria-pressed={to_string(@active)}
      class={[
        "cursor-pointer rounded-field border px-2 py-1.5 text-center text-sm transition",
        @class,
        case {@tone, @active} do
          {"good", true} -> "border-success bg-success text-success-content"
          {"good", false} -> "border-success/50 text-success hover:bg-success/10"
          {"bad", true} -> "border-error bg-error text-error-content"
          {"bad", false} -> "border-error/50 text-error hover:bg-error/10"
          {_, true} -> "border-neutral bg-neutral text-neutral-content"
          {_, false} -> "border-base-300 hover:border-base-content/30 hover:bg-base-200"
        end
      ]}
    >
      {render_slot(@inner_block)}
    </button>
    """
  end

  attr :verdict, :atom, default: nil

  @doc "The ✔ ✖ – ○ mark for a verdict; also used on the queue review page."
  def status_mark(assigns) do
    ~H"""
    <span
      data-status={@verdict || "none"}
      title={status_label(@verdict)}
      class="flex shrink-0 items-center"
    >
      <%= case @verdict do %>
        <% :good -> %>
          <.icon name="hero-check-circle-solid" class="size-6 text-success" />
        <% :bad -> %>
          <.icon name="hero-x-circle-solid" class="size-6 text-error" />
        <% :skip -> %>
          <.icon name="hero-minus-circle" class="size-6 text-base-content/40" />
        <% nil -> %>
          <span class="m-0.5 size-5 rounded-full border-2 border-base-content/25"></span>
      <% end %>
    </span>
    """
  end

  defp status_label(:good), do: "Good"
  defp status_label(:bad), do: "Bad"
  defp status_label(:skip), do: "Skipped"
  defp status_label(nil), do: "Not annotated"

  defp flag_color(:tool_error), do: "text-error"
  defp flag_color(_), do: "text-warning"

  defp source_icon(:claude_code), do: "hero-command-line"
  defp source_icon(:harness), do: "hero-beaker"
  defp source_icon(_), do: "hero-document-text"

  # "Good rate 71% (95% CI 64–77%)", once 10+ traces are rated good or bad.
  defp good_rate(%{good: good, bad: bad}) when good + bad >= 10 do
    {low, high} = Stats.wilson(good, good + bad)
    "Good rate #{pct(good / (good + bad))} (95% CI #{round(low * 100)}–#{pct(high)})"
  end

  defp good_rate(_stats), do: nil

  defp pct(rate), do: "#{round(rate * 100)}%"

  defp card_details(trace) do
    [
      trace.project,
      TraceViewerWeb.Format.local_time(trace.started_at),
      duration(trace.duration_ms),
      cost(trace.cost_usd)
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.intersperse("·")
  end

  defp duration(nil), do: nil
  defp duration(ms) when ms < 60_000, do: "#{div(ms, 1000)}s"
  defp duration(ms) when ms < 3_600_000, do: "#{div(ms, 60_000)}m"
  defp duration(ms), do: "#{div(ms, 3_600_000)}h #{rem(div(ms, 60_000), 60)}m"

  defp cost(nil), do: nil
  defp cost(usd), do: "$#{usd |> Decimal.round(2) |> Decimal.to_string(:normal)}"
end
