defmodule TraceViewerWeb.QueueReviewLive do
  @moduledoc """
  Queue review: the queue's traces on the left, the open trace as a stack of
  collapsible cards in the middle, your annotation on the right.

  Also serves `/traces/:trace_id`: one trace opened from the Traces page, with no queue
  (no list on the left; `j`/`k`/`u` do nothing).

  Expanding, collapsing and showing system cards happen in the browser (`<details>`
  and `JS` commands), so they never reset other cards. The annotation autosaves on
  every change. Hotkeys live in the `.ReviewHotkeys` hook: keys that change data
  arrive as a `"key"` event; the rest (note focus, error jumps, expand all, overlay)
  stay in the browser.
  """
  use TraceViewerWeb, :live_view

  alias Phoenix.LiveView.JS
  alias TraceViewer.{Importer, Reviews, Traces}
  alias TraceViewerWeb.{Format, TracesLive}

  # Per card, so one huge tool result can't slow the page down.
  @max_chars 20_000
  # Top-level steps rendered per batch; the rest load as you scroll.
  @batch 150

  @impl true
  def mount(params, _session, socket) do
    queue = if params["id"], do: Reviews.get_queue!(params["id"])
    title = if queue, do: queue.name, else: Traces.get_trace!(params["trace_id"]).title

    {:ok,
     socket
     |> assign(page_title: title, queue: queue, failure_modes: Reviews.list_failure_modes())
     |> assign(new_mode_form: to_form(%{"name" => ""}))
     |> stream_configure(:nodes, dom_id: &"event-#{&1.event.id}")
     |> stream(:nodes, [])}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    %{queue: queue, reviewer: reviewer} = socket.assigns
    traces = listed_traces(queue, params, reviewer)
    current = Enum.find(traces, &(to_string(&1.id) == params["trace"])) || List.first(traces)

    {:noreply,
     socket
     |> assign(traces: traces, current: current, unannotated?: params["unannotated"] == "1")
     |> assign_listed()
     |> open_trace(current)}
  end

  defp listed_traces(nil, %{"trace_id" => id}, reviewer) do
    trace = Traces.get_trace!(id)
    annotation = Reviews.get_annotation(trace.id, reviewer)
    [%{trace | verdict: annotation && annotation.verdict}]
  end

  defp listed_traces(queue, _params, reviewer), do: Reviews.list_queue_traces(queue, reviewer)

  # The left list. With "Unannotated only", the open trace stays even once rated.
  defp assign_listed(%{assigns: %{traces: traces, current: current}} = socket) do
    listed =
      if socket.assigns.unannotated?,
        do: Enum.filter(traces, &(is_nil(&1.verdict) or &1.id == current.id)),
        else: traces

    assign(socket, listed: listed)
  end

  defp open_trace(socket, nil) do
    socket
    |> assign_annotation(nil)
    |> assign(
      card: [],
      system_count: 0,
      annotation: nil,
      source_kind: nil,
      saved?: false,
      shown: 0,
      more?: false,
      full: MapSet.new()
    )
  end

  defp open_trace(socket, current) do
    trace = Traces.get_trace!(current.id)
    events = Traces.list_events(trace)
    kind = Traces.get_source!(trace.source_id).kind
    importer = Importer.for_kind(kind)
    annotation = Reviews.get_annotation(trace.id, socket.assigns.reviewer)

    socket
    |> watch(trace.id)
    |> assign(
      card: if(importer, do: importer.metadata_card(trace), else: []),
      system_count: Enum.count(events, &(&1.kind == :system)),
      source_kind: kind,
      saved?: false,
      shown: 0,
      full: MapSet.new()
    )
    |> assign_annotation(annotation)
    |> stream(:nodes, [], reset: true)
    |> next_batch(events)
  end

  # Streams the next @batch top-level steps. The tree is rebuilt from the database each
  # time rather than kept in memory: a big trace is several megabytes.
  defp next_batch(socket, events) do
    tree = Traces.event_tree(events)
    batch = Enum.slice(tree, socket.assigns.shown, @batch)
    shown = socket.assigns.shown + length(batch)

    socket
    |> assign(shown: shown, more?: shown < length(tree))
    |> stream(:nodes, batch)
  end

  @impl true
  def handle_event("load_more", _params, %{assigns: %{current: current, more?: true}} = socket) do
    {:noreply, next_batch(socket, Traces.list_events(current))}
  end

  def handle_event("load_more", _params, socket), do: {:noreply, socket}

  def handle_event(_event, _params, %{assigns: %{current: nil}} = socket),
    do: {:noreply, socket}

  def handle_event("verdict", %{"verdict" => verdict}, socket),
    do: {:noreply, save(socket, %{verdict: verdict})}

  def handle_event("save", %{"annotation" => params}, socket),
    do: {:noreply, save(socket, Map.take(params, ["whose", "note", "ideal_output"]))}

  def handle_event("toggle_mode", %{"id" => id}, socket),
    do: {:noreply, toggle_mode(socket, String.to_integer(id))}

  def handle_event("new_mode", %{"name" => name}, socket) do
    case Reviews.create_failure_mode(%{name: String.trim(name)}) do
      {:ok, mode} ->
        {:noreply,
         socket
         |> assign(failure_modes: Reviews.list_failure_modes())
         |> assign(new_mode_form: to_form(%{"name" => ""}))
         |> toggle_mode(mode.id)}

      {:error, _changeset} ->
        {:noreply,
         put_flash(socket, :error, "That failure mode already exists (or has no name).")}
    end
  end

  def handle_event("key", %{"key" => key}, socket), do: {:noreply, key(socket, key)}

  # "Show all" on a card whose content was cut.
  def handle_event("show_all", %{"id" => id}, socket) do
    id = String.to_integer(id)
    socket = assign(socket, full: MapSet.put(socket.assigns.full, id))
    {:noreply, restream(socket, [id])}
  end

  # From a card's pin, the panel's unpin, or `x` on the selected card (id nil if none).
  def handle_event("pin", %{"id" => id}, socket) do
    case Integer.parse(to_string(id)) do
      {id, ""} ->
        {:noreply, pin(socket, id)}

      _ ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "Select a card first (click it, or press [ ] or e), then press x."
         )}
    end
  end

  # Keys that change data or move between traces; the rest are handled in the browser.
  defp key(socket, verdict) when verdict in ~w(g b s),
    do: save(socket, %{verdict: Map.fetch!(%{"g" => :good, "b" => :bad, "s" => :skip}, verdict)})

  defp key(socket, "w") do
    whose = socket.assigns.annotation && socket.assigns.annotation.whose
    save(socket, %{whose: Reviews.next_whose(socket.assigns.source_kind, whose)})
  end

  # A trace opened on its own has no neighbours.
  defp key(%{assigns: %{queue: nil}} = socket, move) when move in ~w(j k u), do: socket

  defp key(socket, "j"),
    do: go(socket, Reviews.neighbour(socket.assigns.listed, socket.assigns.current.id, :next))

  defp key(socket, "k"),
    do: go(socket, Reviews.neighbour(socket.assigns.listed, socket.assigns.current.id, :prev))

  defp key(socket, "u") do
    case Reviews.next_unannotated(socket.assigns.traces, socket.assigns.current.id) do
      nil -> put_flash(socket, :info, "Every trace in this queue is annotated.")
      trace -> go(socket, trace)
    end
  end

  defp key(socket, digit) when digit in ~w(1 2 3 4 5 6 7 8 9) do
    case Enum.at(socket.assigns.failure_modes, String.to_integer(digit) - 1) do
      nil -> socket
      mode -> toggle_mode(socket, mode.id)
    end
  end

  defp key(socket, _other), do: socket

  defp go(socket, nil), do: socket

  defp go(socket, trace),
    do: push_patch(socket, to: review_path(socket.assigns, trace, socket.assigns.unannotated?))

  defp review_path(%{queue: queue}, trace, unannotated?) do
    query = [trace: trace && trace.id] ++ if(unannotated?, do: [unannotated: 1], else: [])
    ~p"/queues/#{queue}?#{query}"
  end

  defp save(%{assigns: %{reviewer: nil}} = socket, _attrs), do: no_name(socket)

  defp save(socket, attrs) do
    %{current: current, reviewer: reviewer} = socket.assigns

    case Reviews.save_annotation(current, reviewer, attrs) do
      {:ok, _} -> saved(socket)
      {:error, _} -> put_flash(socket, :error, "Couldn't save that.")
    end
  end

  defp toggle_mode(%{assigns: %{reviewer: nil}} = socket, _id), do: no_name(socket)

  defp toggle_mode(socket, mode_id) do
    case Reviews.toggle_failure_mode(socket.assigns.current, socket.assigns.reviewer, mode_id) do
      {:ok, _} -> saved(socket)
      {:error, _} -> put_flash(socket, :error, "Couldn't save that.")
    end
  end

  defp pin(%{assigns: %{reviewer: nil}} = socket, _id), do: no_name(socket)

  defp pin(socket, event_id) do
    %{current: current, reviewer: reviewer, pinned_id: old} = socket.assigns

    case Reviews.toggle_first_problem(current, reviewer, event_id) do
      {:ok, _} -> socket |> saved() |> restream([old, event_id])
      {:error, _} -> put_flash(socket, :error, "That step isn't in this trace.")
    end
  end

  # Re-renders only the loaded top-level steps that hold any of these events.
  defp restream(socket, event_ids) do
    socket.assigns.current
    |> Traces.list_events()
    |> Traces.event_tree()
    |> Enum.take(socket.assigns.shown)
    |> Enum.filter(fn node -> Enum.any?(node_ids(node), &(&1 in event_ids)) end)
    |> Enum.reduce(socket, &stream_insert(&2, :nodes, &1))
  end

  defp node_ids(node) do
    report = if node.report, do: [node.report.id], else: []
    [node.event.id | report] ++ Enum.flat_map(node.children, &node_ids/1)
  end

  defp no_name(socket), do: put_flash(socket, :error, "Set your name first (top right).")

  # Other tabs open on the same trace (same reviewer) reload the annotation after a save,
  # so a stale tab can't silently overwrite newer work.
  defp watch(socket, trace_id) do
    %{reviewer: reviewer} = socket.assigns

    if connected?(socket) do
      if old = socket.assigns[:watching],
        do: Phoenix.PubSub.unsubscribe(TraceViewer.PubSub, topic(old, reviewer))

      Phoenix.PubSub.subscribe(TraceViewer.PubSub, topic(trace_id, reviewer))
    end

    assign(socket, watching: trace_id)
  end

  defp topic(trace_id, reviewer), do: "annotation:#{trace_id}:#{reviewer}"

  @impl true
  def handle_info({:annotation_changed, id}, %{assigns: %{current: %{id: id}}} = socket) do
    old_pin = socket.assigns.pinned_id
    socket = refresh(socket)
    {:noreply, restream(socket, [old_pin, socket.assigns.pinned_id])}
  end

  def handle_info({:annotation_changed, _other}, socket), do: {:noreply, socket}

  defp saved(socket) do
    %{current: current, reviewer: reviewer} = socket.assigns

    Phoenix.PubSub.broadcast_from(
      TraceViewer.PubSub,
      self(),
      topic(current.id, reviewer),
      {:annotation_changed, current.id}
    )

    socket |> refresh() |> assign(saved?: true)
  end

  # Reloads the annotation and updates the open trace's status mark in the list.
  defp refresh(socket) do
    %{current: current, reviewer: reviewer, traces: traces} = socket.assigns
    annotation = Reviews.get_annotation(current.id, reviewer)

    traces =
      Enum.map(
        traces,
        &if(&1.id == current.id, do: %{&1 | verdict: annotation.verdict}, else: &1)
      )

    socket
    |> assign(traces: traces)
    |> assign_listed()
    |> assign_annotation(annotation)
  end

  defp assign_annotation(socket, annotation) do
    form =
      to_form(
        %{
          "whose" => to_string(annotation && annotation.whose),
          "note" => annotation && annotation.note,
          "ideal_output" => annotation && annotation.ideal_output
        },
        as: :annotation
      )

    tagged = if annotation, do: Enum.map(annotation.failure_modes, & &1.id), else: []

    assign(socket,
      annotation: annotation,
      form: form,
      tagged: tagged,
      pinned_id: annotation && annotation.first_problem_event_id
    )
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      reviewer={@reviewer}
      return_to={return_to(@queue, @current)}
      active={if(@queue, do: :queues, else: :traces)}
    >
      <div
        id="queue-review"
        phx-hook=".ReviewHotkeys"
        class={[
          "grid gap-6",
          if(@queue,
            do: "lg:grid-cols-[16rem_minmax(0,1fr)_18rem]",
            else: "lg:grid-cols-[minmax(0,1fr)_18rem]"
          )
        ]}
      >
        <aside
          :if={@queue}
          class="lg:sticky lg:top-6 lg:max-h-[calc(100vh-3rem)] lg:self-start lg:overflow-y-auto"
        >
          <div class="mb-3 flex items-center gap-2 px-1">
            <.link navigate={~p"/queues"} class="text-base-content/50 hover:text-base-content">
              <.icon name="hero-arrow-left" class="size-4" />
            </.link>
            <h1 id="queue-name" class="truncate font-semibold">{@queue.name}</h1>
            <span id="queue-count" class="badge badge-sm badge-neutral">{length(@traces)}</span>
          </div>
          <.link
            :if={@current}
            id="unannotated-toggle"
            patch={review_path(assigns, @current, !@unannotated?)}
            role="switch"
            aria-checked={to_string(@unannotated?)}
            class="group mb-3 flex items-center gap-2 rounded-field px-2 py-1.5 text-sm text-base-content/70 transition hover:bg-base-200"
          >
            <span class="relative h-4 w-7 rounded-full bg-base-300 transition group-aria-checked:bg-primary">
              <span class="absolute left-0.5 top-0.5 size-3 rounded-full bg-base-100 shadow transition group-aria-checked:translate-x-3"></span>
            </span>
            Unannotated only
          </.link>
          <ul id="queue-traces" class="space-y-1">
            <li
              :for={trace <- @listed}
              id={"queue-trace-#{trace.id}"}
              aria-current={if @current && trace.id == @current.id, do: "page"}
              class="rounded-field transition aria-[current]:bg-primary/10 aria-[current]:ring-1 aria-[current]:ring-primary/40"
            >
              <.link
                patch={~p"/queues/#{@queue}?trace=#{trace.id}"}
                class="flex items-start gap-2 rounded-field px-2 py-2 hover:bg-base-200"
              >
                <TracesLive.status_mark verdict={trace.verdict} />
                <span class="min-w-0">
                  <span class="line-clamp-2 text-sm font-medium">{trace.title || "(untitled)"}</span>
                  <span class="text-xs text-base-content/60">{Format.local_time(trace.started_at)}</span>
                </span>
              </.link>
            </li>
          </ul>
        </aside>

        <section id="trace-view" class="hide-system min-w-0">
          <%= if @current do %>
            <div class="mb-3 flex items-start justify-between gap-3">
              <h2 id="trace-title" class="line-clamp-2 text-lg font-semibold">
                {@current.title || "(untitled)"}
              </h2>
              <button
                :if={@system_count > 0}
                type="button"
                id="toggle-system"
                phx-click={JS.toggle_class("hide-system", to: "#trace-view")}
                class="flex shrink-0 cursor-pointer items-center gap-1.5 rounded-field border border-base-300 px-2.5 py-1 text-xs text-base-content/70 transition hover:bg-base-200"
              >
                <.icon name="hero-eye" class="size-3.5" />
                <span class="system-label-show">Show system messages</span>
                <span class="system-label-hide">Hide system messages</span>
                ({@system_count}) <kbd class="kbd kbd-xs">c</kbd>
              </button>
            </div>

            <p
              id="hotkey-hints"
              class="mb-2 flex flex-wrap items-center gap-x-3 gap-y-1 text-xs text-base-content/50"
            >
              <span><kbd class="kbd kbd-xs">e / E</kbd> errors</span>
              <span><kbd class="kbd kbd-xs">o</kbd> expand all</span>
              <span><kbd class="kbd kbd-xs">u</kbd> next unannotated</span>
              <span><kbd class="kbd kbd-xs">[ / ]</kbd> select card</span>
              <span><kbd class="kbd kbd-xs">x</kbd> pin selected card</span>
              <button
                type="button"
                phx-click={JS.toggle(to: "#hotkey-overlay", display: "flex")}
                class="cursor-pointer transition hover:text-base-content"
              >
                <kbd class="kbd kbd-xs">?</kbd> all keys
              </button>
            </p>

            <details
              id="trace-details"
              open
              class="mb-2 rounded-box border border-base-300 bg-base-100"
            >
              <summary class="cursor-pointer select-none px-4 py-2 text-sm font-medium">
                Trace details
                <span class="ml-2 font-normal text-base-content/60">
                  {Format.local_time(@current.started_at)}
                </span>
              </summary>
              <dl class="grid gap-x-6 gap-y-1 px-4 pb-3 text-sm sm:grid-cols-2">
                <div :for={{label, value} <- @card} class="flex min-w-0 gap-2">
                  <dt class="shrink-0 text-base-content/60">{label}</dt>
                  <dd class="max-h-24 min-w-0 overflow-y-auto break-words">{value}</dd>
                </div>
              </dl>
            </details>

            <div
              id="events"
              phx-update="stream"
              phx-viewport-bottom={@more? && "load_more"}
              class="space-y-2"
            >
              <div
                id="no-events"
                class="hidden p-6 text-center text-sm text-base-content/60 only:block"
              >
                This trace has no steps.
              </div>
              <.tree_node
                :for={{dom_id, node} <- @streams.nodes}
                id={dom_id}
                node={node}
                nested={false}
                pinned_id={@pinned_id}
                full={@full}
              />
            </div>
          <% else %>
            <div
              id="empty-queue"
              class="rounded-box border border-dashed border-base-300 p-10 text-center text-sm text-base-content/60"
            >
              This queue is empty. Add traces from the <.link
                navigate={~p"/traces"}
                class="font-medium text-primary hover:underline"
              >
                Traces page
              </.link>.
            </div>
          <% end %>
        </section>

        <aside :if={@current} class="lg:sticky lg:top-6 lg:self-start">
          <.annotation
            annotation={@annotation}
            failure_modes={@failure_modes}
            tagged={@tagged}
            form={@form}
            new_mode_form={@new_mode_form}
            whose_options={Reviews.whose_options(@source_kind)}
            saved?={@saved?}
            back={review_link(assigns, :prev)}
            next={review_link(assigns, :next)}
          />
        </aside>
      </div>

      <.hotkey_overlay />
    </Layouts.app>

    <script :type={Phoenix.LiveView.ColocatedHook} name=".ReviewHotkeys">
      // Data-changing keys go to the server as "key"; the rest stay in the browser.
      // Ignored while typing, except esc (which leaves the field).
      const SERVER_KEYS = /^[gbswjku1-9]$/

      export default {
        mounted() {
          this.errorIndex = -1
          this.onKey = (e) => {
            const t = e.target
            const typing = t.matches("input, textarea, select") || t.isContentEditable
            const overlay = document.getElementById("hotkey-overlay")

            if (e.key === "Escape") {
              if (typing) t.blur()
              this.js().hide(overlay)
              return
            }
            if (typing || e.metaKey || e.ctrlKey || e.altKey) return

            if (SERVER_KEYS.test(e.key)) {
              this.errorIndex = -1
              this.pushEvent("key", { key: e.key })
            } else if (e.key === "x") {
              const card = this.selected?.isConnected ? this.selected : null
              this.pushEvent("pin", { id: card ? card.dataset.eventId : null })
            } else if (e.key === "n") {
              document.getElementById("annotation_note")?.focus()
            } else if (e.key === "i") {
              document.getElementById("annotation_ideal_output")?.focus()
            } else if (e.key === "e" || e.key === "E") {
              this.jumpToError(e.key === "e" ? 1 : -1)
            } else if (e.key === "]" || e.key === "[") {
              this.step(e.key === "]" ? 1 : -1)
            } else if (e.key === "c") {
              document.getElementById("toggle-system")?.click()
            } else if (e.key === "o") {
              const all = [...document.querySelectorAll("#trace-view details")]
              const open = all.some((d) => !d.open)
              all.forEach((d) => (open ? this.js().setAttribute(d, "open", "") : this.js().removeAttribute(d, "open")))
            } else if (e.key === "?") {
              this.js().toggle(overlay, { display: "flex" })
            } else {
              return
            }
            e.preventDefault()
          }
          window.addEventListener("keydown", this.onKey)

          // Clicking a card selects it for x (sticky through server updates).
          this.el.addEventListener("click", (e) => {
            const card = e.target.closest("#events [data-event-id]")
            if (card) this.select(card)
          })
        },
        destroyed() {
          window.removeEventListener("keydown", this.onKey)
        },
        // Marks one card as selected, for x.
        select(card) {
          if (this.selected && this.selected !== card) this.js().removeAttribute(this.selected, "data-selected")
          this.selected = card
          this.js().setAttribute(card, "data-selected", "")
        },
        // Selects the next / previous visible card (hidden system cards and closed blocks skipped).
        step(dir) {
          const cards = [...document.querySelectorAll("#events [data-event-id]")].filter((c) => c.offsetParent !== null)
          if (cards.length === 0) return
          const i = cards.indexOf(this.selected)
          const next = i < 0 ? (dir > 0 ? 0 : cards.length - 1) : Math.max(0, Math.min(cards.length - 1, i + dir))
          this.select(cards[next])
          cards[next].scrollIntoView({ block: "nearest" })
        },
        // Scrolls to the next / previous error card and selects it, opening any closed block around it.
        jumpToError(step) {
          const cards = [...document.querySelectorAll("#events [data-error]")]
          if (cards.length === 0) return
          this.errorIndex = (this.errorIndex + step + cards.length) % cards.length
          const card = cards[this.errorIndex]
          for (let d = card.parentElement.closest("details"); d; d = d.parentElement.closest("details")) {
            d.open = true
          }
          this.select(card)
          card.scrollIntoView({ block: "center", behavior: "smooth" })
          card.classList.add("ring-2", "ring-error")
          setTimeout(() => card.classList.remove("ring-2", "ring-error"), 1200)
        }
      }
    </script>
    """
  end

  ## Cards

  attr :id, :string, required: true
  attr :node, :map, required: true
  attr :nested, :boolean, required: true
  attr :pinned_id, :any, required: true
  attr :full, MapSet, required: true, doc: "ids of cut cards opened with Show all"

  defp tree_node(%{node: %{event: %{kind: :subagent}}} = assigns) do
    ~H"""
    <details
      id={@id}
      open
      data-event-id={@node.event.id}
      data-pinned={@pinned_id == @node.event.id}
      class={[
        "rounded-box border border-secondary/40 bg-secondary/5",
        selectable(),
        @pinned_id == @node.event.id && pinned()
      ]}
    >
      <summary class="flex cursor-pointer select-none items-center gap-2 px-4 py-2 text-sm">
        <.icon name="hero-user-group" class="size-4 text-secondary" />
        <span class="font-medium">Subagent · {@node.event.name}</span>
        <span class="text-base-content/60">
          ({length(@node.children)} {if length(@node.children) == 1, do: "step", else: "steps"})
        </span>
        <.pin event={@node.event} pinned={@pinned_id == @node.event.id} />
        <span class="shrink-0 text-xs text-base-content/50">
          {Format.local_clock(@node.event.timestamp)}
        </span>
      </summary>
      <div class="space-y-2 border-l-2 border-secondary/30 pb-3 pl-3 pr-3 ml-4">
        <.content event={@node.event} lines={6} full={@node.event.id in @full} />
        <.tree_node
          :for={child <- @node.children}
          id={"event-#{child.event.id}"}
          node={child}
          nested={true}
          pinned_id={@pinned_id}
          full={@full}
        />
        <.card
          :if={@node.report}
          id={"event-#{@node.report.id}"}
          event={@node.report}
          label="Report"
          pinned={@pinned_id == @node.report.id}
          full={@node.report.id in @full}
        />
      </div>
    </details>
    """
  end

  defp tree_node(assigns) do
    ~H"""
    <.card
      id={@id}
      event={@node.event}
      label={label(@node.event, @nested)}
      pinned={@pinned_id == @node.event.id}
      full={@node.event.id in @full}
    />
    """
  end

  attr :id, :string, required: true
  attr :event, :map, required: true
  attr :label, :string, required: true
  attr :pinned, :boolean, required: true
  attr :full, :boolean, required: true

  defp card(assigns) do
    ~H"""
    <details
      id={@id}
      open
      data-kind={@event.kind}
      data-error={@event.is_error}
      data-system={@event.kind == :system}
      data-event-id={@event.id}
      data-pinned={@pinned}
      class={[
        "rounded-box border bg-base-100",
        selectable(),
        @pinned && pinned(),
        @event.is_error && "border-error/60 bg-error/5",
        !@event.is_error && @event.kind == :system &&
          "border-base-300 bg-base-200/60 text-base-content/70",
        !@event.is_error && @event.kind != :system && "border-base-300"
      ]}
    >
      <summary class="flex cursor-pointer select-none items-center gap-2 px-4 py-2 text-sm">
        <.icon name={kind_icon(@event.kind)} class={["size-4", kind_color(@event.kind)]} />
        <span class="font-medium">{@label}</span>
        <span :if={@event.is_error} class="flex items-center gap-1 text-xs font-medium text-error">
          <.icon name="hero-x-circle-solid" class="size-4" /> error
        </span>
        <span
          :if={@event.is_correction}
          data-correction
          class="flex items-center gap-1 text-xs font-medium text-warning"
        >
          <.icon name="hero-exclamation-triangle" class="size-4" /> correction
        </span>
        <span :if={@event.call_id} class="truncate font-mono text-xs text-base-content/40">
          {@event.call_id}
        </span>
        <.pin event={@event} pinned={@pinned} />
        <span class="shrink-0 text-xs text-base-content/50">
          {Format.local_clock(@event.timestamp)}
        </span>
      </summary>
      <div class="px-4 pb-3">
        <.content
          event={@event}
          lines={if(@event.kind == :tool_result, do: 3, else: 12)}
          full={@full}
        />
      </div>
    </details>
    """
  end

  defp selectable,
    do:
      "transition-shadow data-selected:outline-2 data-selected:outline-offset-2 data-selected:outline-primary/40"

  defp pinned, do: "ring-2 ring-warning"

  attr :event, :map, required: true
  attr :pinned, :boolean, required: true

  # Pushed right by ml-auto, next to the time. Faint until hovered, unless pinned.
  defp pin(assigns) do
    ~H"""
    <span
      :if={@pinned}
      class="ml-auto flex shrink-0 items-center gap-1 rounded-full bg-warning/15 px-2 py-0.5 text-xs font-medium text-warning"
    >
      first problem
    </span>
    <button
      type="button"
      data-pin
      phx-click="pin"
      phx-value-id={@event.id}
      title={if @pinned, do: "Unpin (x)", else: "Pin as the first problem (x)"}
      aria-pressed={to_string(@pinned)}
      class={[
        "flex shrink-0 cursor-pointer items-center rounded-field p-0.5 transition hover:bg-base-200 aria-pressed:text-warning",
        !@pinned && "ml-auto text-base-content/30 hover:text-base-content"
      ]}
    >
      <.icon name={if @pinned, do: "hero-map-pin-solid", else: "hero-map-pin"} class="size-4" />
    </button>
    """
  end

  attr :event, :map, required: true
  attr :lines, :integer, required: true
  attr :full, :boolean, required: true

  # Long text is clamped to `lines` with a Show more toggle; past @max_chars it's cut
  # until Show all is pressed.
  defp content(assigns) do
    text = assigns.event.content || ""
    shown = if assigns.full, do: text, else: String.slice(text, 0, @max_chars)

    assigns =
      assign(assigns,
        shown: shown,
        cut: String.length(text) - String.length(shown),
        long?: long?(shown, assigns.lines),
        target: "content-#{assigns.event.id}"
      )

    ~H"""
    <div :if={@shown != ""}>
      <%!-- phx-no-format: pre-wrap would show the formatter's newlines and indent. --%>
      <div
        id={@target}
        phx-no-format
        class={[
          "whitespace-pre-wrap break-words text-sm",
          @event.kind == :tool_call && "font-mono text-xs",
          @event.kind == :tool_result && "font-mono text-xs",
          @long? && @lines == 3 && "line-clamp-3",
          @long? && @lines == 6 && "line-clamp-6",
          @long? && @lines == 12 && "line-clamp-12"
        ]}
      >{@shown}</div>
      <button
        :if={@long?}
        type="button"
        phx-click={
          JS.toggle_class("line-clamp-#{@lines}", to: "##{@target}")
          |> JS.toggle(to: "##{@target}-more", display: "inline")
          |> JS.toggle(to: "##{@target}-less", display: "inline")
        }
        class="mt-1 cursor-pointer text-xs font-medium text-primary hover:underline"
      >
        <span id={"#{@target}-more"}>Show more</span>
        <span id={"#{@target}-less"} class="hidden">Show less</span>
      </button>
      <p :if={@cut > 0} id={"cut-#{@event.id}"} class="mt-1 text-xs italic text-base-content/50">
        … {Format.number(@cut)} more characters not shown ·
        <button
          type="button"
          id={"show-all-#{@event.id}"}
          phx-click="show_all"
          phx-value-id={@event.id}
          class="cursor-pointer font-medium not-italic text-primary hover:underline"
        >
          Show all
        </button>
      </p>
    </div>
    """
  end

  defp long?(text, lines),
    do:
      length(String.split(text, "\n", parts: lines + 2)) > lines or
        String.length(text) > lines * 110

  defp label(%{kind: :user}, false), do: "You"
  defp label(%{kind: :user}, true), do: "Brief"
  defp label(%{kind: :assistant}, false), do: "Claude"
  defp label(%{kind: :assistant}, true), do: "Subagent"
  defp label(%{kind: :tool_call, name: name}, _), do: with_name("Tool call", name)
  defp label(%{kind: :tool_result, name: name}, _), do: with_name("Tool result", name)
  defp label(%{kind: :system}, _), do: "System"

  defp with_name(kind, nil), do: kind
  defp with_name(kind, name), do: "#{kind} · #{name}"

  defp kind_icon(:user), do: "hero-user"
  defp kind_icon(:assistant), do: "hero-sparkles"
  defp kind_icon(:tool_call), do: "hero-wrench-screwdriver"
  defp kind_icon(:tool_result), do: "hero-arrow-uturn-left"
  defp kind_icon(_), do: "hero-cog-6-tooth"

  defp kind_color(:user), do: "text-info"
  defp kind_color(:assistant), do: "text-primary"
  defp kind_color(_), do: "text-base-content/50"

  ## Right column

  defp return_to(nil, current), do: ~p"/traces/#{current}"
  defp return_to(queue, current), do: ~p"/queues/#{queue}?#{%{trace: current && current.id}}"

  defp review_link(assigns, direction) do
    case Reviews.neighbour(assigns.listed, assigns.current.id, direction) do
      nil -> nil
      trace -> review_path(assigns, trace, assigns.unannotated?)
    end
  end

  attr :annotation, :any, required: true
  attr :failure_modes, :list, required: true
  attr :tagged, :list, required: true
  attr :form, Phoenix.HTML.Form, required: true
  attr :new_mode_form, Phoenix.HTML.Form, required: true
  attr :whose_options, :list, required: true
  attr :saved?, :boolean, required: true
  attr :back, :string, required: true
  attr :next, :string, required: true

  defp annotation(assigns) do
    assigns = assign(assigns, :verdict, assigns.annotation && assigns.annotation.verdict)

    ~H"""
    <div id="annotation" class="space-y-5 rounded-box border border-base-300 bg-base-100 p-4 text-sm">
      <section>
        <h3 class="mb-2 font-medium">Pass / Fail</h3>
        <div class="grid grid-cols-2 gap-2">
          <.verdict_button verdict={:good} current={@verdict} key="g" icon="hero-hand-thumb-up">
            Good
          </.verdict_button>
          <.verdict_button verdict={:bad} current={@verdict} key="b" icon="hero-hand-thumb-down">
            Bad
          </.verdict_button>
        </div>
        <button
          type="button"
          id="verdict-skip"
          phx-click="verdict"
          phx-value-verdict="skip"
          aria-pressed={to_string(@verdict == :skip)}
          class="mt-2 flex w-full cursor-pointer items-center justify-center gap-1.5 rounded-field py-1 text-xs text-base-content/60 transition hover:bg-base-200 aria-pressed:bg-base-200 aria-pressed:font-medium aria-pressed:text-base-content"
        >
          Skip <kbd class="kbd kbd-xs">s</kbd>
        </button>
      </section>

      <section>
        <h3 class="mb-2 font-medium">Axial code (failure mode)</h3>
        <div id="failure-modes" class="flex flex-wrap gap-1.5">
          <button
            :for={{mode, i} <- Enum.with_index(@failure_modes, 1)}
            type="button"
            id={"mode-#{mode.id}"}
            phx-click="toggle_mode"
            phx-value-id={mode.id}
            aria-pressed={to_string(mode.id in @tagged)}
            class="flex cursor-pointer items-center gap-1.5 rounded-full border border-base-300 py-0.5 pl-1 pr-2.5 text-xs transition hover:border-error/50 aria-pressed:border-error aria-pressed:bg-error/10 aria-pressed:text-error"
          >
            <kbd class={["kbd kbd-xs", i > 9 && "invisible"]}>{i}</kbd>
            {mode.name}
          </button>
        </div>
        <.form for={@new_mode_form} id="new-mode-form" phx-submit="new_mode" class="mt-2">
          <%!-- A new id per added mode swaps in an empty field: LiveView won't clear a focused one. --%>
          <input
            type="text"
            name={@new_mode_form[:name].name}
            id={"new-mode-name-#{length(@failure_modes)}"}
            value={@new_mode_form[:name].value}
            placeholder="+ new mode, then enter"
            autocomplete="off"
            class="w-full rounded-field border border-dashed border-base-300 bg-transparent px-2 py-1 text-xs placeholder:text-base-content/50 focus:border-solid focus:border-primary focus:outline-none"
          />
        </.form>
      </section>

      <.form for={@form} id="annotation-form" phx-change="save" phx-submit="save" class="space-y-1">
        <.input
          type="select"
          field={@form[:whose]}
          label="Whose problem  (w)"
          prompt="Not set"
          options={Enum.map(@whose_options, &{whose_label(&1), to_string(&1)})}
        />
        <.input
          type="textarea"
          field={@form[:note]}
          label="Open code (note)  (n)"
          rows="4"
          placeholder="What went wrong, in your words"
        />
        <.input
          type="textarea"
          field={@form[:ideal_output]}
          label="Ideal output  (i)"
          rows="4"
          placeholder="What a good answer would have said or done"
        />
      </.form>

      <section id="first-problem">
        <h3 class="mb-1 flex items-center gap-1.5 font-medium">
          First problem <kbd class="kbd kbd-xs">x</kbd>
        </h3>
        <%= if event = @annotation && @annotation.first_problem_event do %>
          <div class="flex items-center gap-2">
            <.icon name="hero-map-pin-solid" class="size-4 text-warning" />
            <a href={"#event-#{event.id}"} class="font-medium text-primary hover:underline">
              step {event.seq + 1}
            </a>
            <button
              type="button"
              id="unpin"
              phx-click="pin"
              phx-value-id={event.id}
              title="Unpin"
              class="ml-auto cursor-pointer rounded-field p-0.5 text-base-content/50 transition hover:bg-base-200 hover:text-base-content"
            >
              <.icon name="hero-x-mark" class="size-4" />
            </button>
          </div>
        <% else %>
          <p class="text-xs text-base-content/50">Not pinned · select a card, press x</p>
        <% end %>
      </section>

      <p id="saved" class="flex items-center gap-1 text-xs text-base-content/50">
        <%= if @saved? do %>
          <.icon name="hero-check" class="size-3.5 text-success" /> Saved
        <% else %>
          Changes save automatically
        <% end %>
      </p>

      <nav class="grid grid-cols-2 gap-2 border-t border-base-300 pt-4">
        <.step_link id="back" to={@back} key="k">
          <.icon name="hero-chevron-left" class="size-4" /> Back
        </.step_link>
        <.step_link id="next" to={@next} key="j">
          Next <.icon name="hero-chevron-right" class="size-4" />
        </.step_link>
      </nav>
      <button
        type="button"
        phx-click={JS.toggle(to: "#hotkey-overlay", display: "flex")}
        class="w-full cursor-pointer text-center text-xs text-base-content/50 hover:text-base-content"
      >
        Hotkeys <kbd class="kbd kbd-xs">?</kbd>
      </button>
    </div>
    """
  end

  attr :verdict, :atom, required: true
  attr :current, :atom, required: true
  attr :key, :string, required: true
  attr :icon, :string, required: true
  slot :inner_block, required: true

  defp verdict_button(assigns) do
    ~H"""
    <button
      type="button"
      id={"verdict-#{@verdict}"}
      phx-click="verdict"
      phx-value-verdict={@verdict}
      aria-pressed={to_string(@current == @verdict)}
      class={[
        "flex cursor-pointer items-center justify-center gap-1.5 rounded-field border px-3 py-2 font-medium transition active:scale-95",
        @verdict == :good &&
          "border-success/40 text-success hover:bg-success/10 aria-pressed:bg-success aria-pressed:text-success-content",
        @verdict == :bad &&
          "border-error/40 text-error hover:bg-error/10 aria-pressed:bg-error aria-pressed:text-error-content"
      ]}
    >
      <.icon name={@icon} class="size-4" />
      {render_slot(@inner_block)}
      <kbd class="kbd kbd-xs text-base-content">{@key}</kbd>
    </button>
    """
  end

  attr :id, :string, required: true
  attr :to, :string, default: nil
  attr :key, :string, required: true
  slot :inner_block, required: true

  defp step_link(%{to: nil} = assigns) do
    ~H"""
    <span
      id={@id}
      class="flex items-center justify-center gap-1 rounded-field border border-base-300 py-1.5 text-base-content/30"
    >
      {render_slot(@inner_block)}
    </span>
    """
  end

  defp step_link(assigns) do
    ~H"""
    <.link
      id={@id}
      patch={@to}
      class="flex items-center justify-center gap-1 rounded-field border border-base-300 py-1.5 font-medium transition hover:bg-base-200"
    >
      {render_slot(@inner_block)}
      <kbd class="kbd kbd-xs">{@key}</kbd>
    </.link>
    """
  end

  defp whose_label(:claude_work), do: "Claude's work"
  defp whose_label(:claude_review_missed), do: "Claude's review missed it"
  defp whose_label(:not_claude), do: "Not Claude"
  defp whose_label(:model), do: "Model"
  defp whose_label(:harness), do: "Harness"
  defp whose_label(:task), do: "Task"

  @hotkeys [
    {"g / b / s", "Good / bad / skip"},
    {"1 – 9", "Toggle failure mode N"},
    {"w", "Cycle whose problem"},
    {"n", "Write a note (open code)"},
    {"i", "Write the ideal output"},
    {"esc", "Leave the text field"},
    {"j / k", "Next / previous trace"},
    {"u", "Next unannotated trace"},
    {"[ / ]", "Select previous / next card"},
    {"x", "Pin the selected card as first problem"},
    {"e / E", "Next / previous error card"},
    {"c", "Show or hide system cards"},
    {"o", "Expand or collapse all cards"},
    {"?", "This list"}
  ]

  defp hotkey_overlay(assigns) do
    assigns = assign(assigns, :hotkeys, @hotkeys)

    ~H"""
    <TraceViewerWeb.Hotkeys.overlay keys={@hotkeys} />
    """
  end
end
