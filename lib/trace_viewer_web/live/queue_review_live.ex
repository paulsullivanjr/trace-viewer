defmodule TraceViewerWeb.QueueReviewLive do
  @moduledoc """
  Queue review, read-only (step 5): the queue's traces on the left, the open trace
  as a stack of collapsible cards in the middle, your annotation on the right.

  Expanding, collapsing and showing system cards happen in the browser (`<details>`
  and `JS` commands), so they never reset other cards. Rating, Back / Next and the
  review hotkeys come in step 6.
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
  def mount(%{"id" => id}, _session, socket) do
    queue = Reviews.get_queue!(id)

    {:ok,
     socket
     |> assign(page_title: queue.name, queue: queue)
     |> stream_configure(:nodes, dom_id: &"event-#{&1.event.id}")
     |> stream(:nodes, [])}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    %{queue: queue, reviewer: reviewer} = socket.assigns
    traces = Reviews.list_queue_traces(queue, reviewer)
    current = Enum.find(traces, &(to_string(&1.id) == params["trace"])) || List.first(traces)

    {:noreply,
     socket
     |> assign(traces: traces, current: current)
     |> open_trace(current)}
  end

  defp open_trace(socket, nil) do
    assign(socket,
      card: [],
      system_count: 0,
      annotation: nil,
      first_problem: nil,
      shown: 0,
      more?: false
    )
  end

  defp open_trace(socket, current) do
    trace = Traces.get_trace!(current.id)
    events = Traces.list_events(trace)
    importer = Importer.for_kind(Traces.get_source!(trace.source_id).kind)
    annotation = Reviews.get_annotation(trace.id, socket.assigns.reviewer)

    first_problem =
      annotation && annotation.first_problem_event_id &&
        Enum.find(events, &(&1.id == annotation.first_problem_event_id))

    socket
    |> assign(
      card: if(importer, do: importer.metadata_card(trace), else: []),
      system_count: Enum.count(events, &(&1.kind == :system)),
      annotation: annotation,
      first_problem: first_problem,
      shown: 0
    )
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

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      reviewer={@reviewer}
      return_to={~p"/queues/#{@queue}?#{%{trace: @current && @current.id}}"}
      active={:queues}
    >
      <div class="grid gap-6 lg:grid-cols-[16rem_minmax(0,1fr)_18rem]">
        <aside class="lg:sticky lg:top-6 lg:max-h-[calc(100vh-3rem)] lg:self-start lg:overflow-y-auto">
          <div class="mb-3 flex items-center gap-2 px-1">
            <.link navigate={~p"/queues"} class="text-base-content/50 hover:text-base-content">
              <.icon name="hero-arrow-left" class="size-4" />
            </.link>
            <h1 id="queue-name" class="truncate font-semibold">{@queue.name}</h1>
            <span id="queue-count" class="badge badge-sm badge-neutral">{length(@traces)}</span>
          </div>
          <ul id="queue-traces" class="space-y-1">
            <li
              :for={trace <- @traces}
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
                <span class="system-label-hide">Hide system messages</span> ({@system_count})
              </button>
            </div>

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
          <.annotation annotation={@annotation} first_problem={@first_problem} />
        </aside>
      </div>
    </Layouts.app>
    """
  end

  ## Cards

  attr :id, :string, required: true
  attr :node, :map, required: true
  attr :nested, :boolean, required: true

  defp tree_node(%{node: %{event: %{kind: :subagent}}} = assigns) do
    ~H"""
    <details id={@id} open class="rounded-box border border-secondary/40 bg-secondary/5">
      <summary class="flex cursor-pointer select-none items-center gap-2 px-4 py-2 text-sm">
        <.icon name="hero-user-group" class="size-4 text-secondary" />
        <span class="font-medium">Subagent · {@node.event.name}</span>
        <span class="text-base-content/60">
          ({length(@node.children)} {if length(@node.children) == 1, do: "step", else: "steps"})
        </span>
        <span class="ml-auto text-xs text-base-content/50">
          {Format.local_clock(@node.event.timestamp)}
        </span>
      </summary>
      <div class="space-y-2 border-l-2 border-secondary/30 pb-3 pl-3 pr-3 ml-4">
        <.content event={@node.event} lines={6} />
        <.tree_node
          :for={child <- @node.children}
          id={"event-#{child.event.id}"}
          node={child}
          nested={true}
        />
        <.card
          :if={@node.report}
          id={"event-#{@node.report.id}"}
          event={@node.report}
          label="Report"
        />
      </div>
    </details>
    """
  end

  defp tree_node(assigns) do
    ~H"""
    <.card id={@id} event={@node.event} label={label(@node.event, @nested)} />
    """
  end

  attr :id, :string, required: true
  attr :event, :map, required: true
  attr :label, :string, required: true

  defp card(assigns) do
    ~H"""
    <details
      id={@id}
      open
      data-kind={@event.kind}
      data-error={@event.is_error}
      data-system={@event.kind == :system}
      class={[
        "rounded-box border bg-base-100",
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
        <span class="ml-auto shrink-0 text-xs text-base-content/50">
          {Format.local_clock(@event.timestamp)}
        </span>
      </summary>
      <div class="px-4 pb-3">
        <.content event={@event} lines={if(@event.kind == :tool_result, do: 3, else: 12)} />
      </div>
    </details>
    """
  end

  attr :event, :map, required: true
  attr :lines, :integer, required: true

  # Long text is clamped to `lines` with a Show more toggle; past @max_chars it's cut.
  defp content(assigns) do
    text = assigns.event.content || ""
    shown = String.slice(text, 0, @max_chars)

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
        … {Format.number(@cut)} more characters not shown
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

  attr :annotation, :any, required: true
  attr :first_problem, :any, required: true

  defp annotation(assigns) do
    ~H"""
    <div id="annotation" class="space-y-3 rounded-box border border-base-300 bg-base-100 p-4 text-sm">
      <p class="font-medium">Your annotation</p>
      <%= if @annotation && @annotation.verdict do %>
        <p class="flex items-center gap-2">
          <TracesLive.status_mark verdict={@annotation.verdict} />
          {@annotation.verdict |> to_string() |> String.capitalize()}
        </p>
        <div :if={@annotation.failure_modes != []}>
          <p class="mb-1 text-xs text-base-content/60">Failure modes</p>
          <div class="flex flex-wrap gap-1">
            <span :for={mode <- @annotation.failure_modes} class="badge badge-sm badge-outline">
              {mode.name}
            </span>
          </div>
        </div>
        <div :if={@annotation.whose}>
          <p class="text-xs text-base-content/60">Whose problem</p>
          <p class="font-mono text-xs">{@annotation.whose}</p>
        </div>
        <div :if={@annotation.note}>
          <p class="text-xs text-base-content/60">Note</p>
          <p class="whitespace-pre-wrap">{@annotation.note}</p>
        </div>
        <div :if={@first_problem}>
          <p class="text-xs text-base-content/60">First problem</p>
          <a href={"#event-#{@first_problem.id}"} class="text-primary hover:underline">
            step {@first_problem.seq + 1}
          </a>
        </div>
      <% else %>
        <p class="text-base-content/60">Not annotated yet.</p>
      <% end %>
      <p class="border-t border-base-300 pt-3 text-xs text-base-content/50">
        Rating and notes arrive in the next step.
      </p>
    </div>
    """
  end
end
