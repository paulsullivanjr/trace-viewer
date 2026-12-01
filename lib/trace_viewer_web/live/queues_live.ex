defmodule TraceViewerWeb.QueuesLive do
  @moduledoc """
  The Queues page: every annotation queue with its size, the current reviewer's
  progress and bad count, and the Analyse results sidebar: failure-mode counts for a
  queue or All, and the Categorise step, whose suggestions change nothing until accepted.
  """
  use TraceViewerWeb, :live_view

  alias TraceViewer.{Categoriser, Reviews, Traces}
  alias TraceViewer.Categoriser.Manual
  alias TraceViewer.Traces.Filters
  alias TraceViewerWeb.Format

  @impl true
  def mount(_params, _session, socket) do
    queues = Reviews.list_queues_with_counts(socket.assigns.reviewer)

    {:ok,
     socket
     |> assign(
       page_title: "Queues",
       sources: Traces.list_sources(),
       show_form: false,
       form: to_form(Reviews.change_queue(), as: :queue),
       queue_list: Reviews.list_queues(),
       categorising: false,
       # Decided once, so the note on the page matches what Categorise does.
       backend: Categoriser.backend(),
       # A Manual request waiting for its pasted answer: %{prompt, scope, annotation_ids}
       manual: nil,
       answer_form: nil
     )
     |> stream_configure(:queues, dom_id: &"queues-#{&1.queue.id}")
     |> stream(:queues, queues)}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    scope =
      case Enum.find(socket.assigns.queue_list, &(to_string(&1.id) == params["scope"])) do
        nil -> :all
        queue -> queue.id
      end

    # A pending manual prompt was for the old scope, so it closes.
    {:noreply, socket |> assign(scope: scope, manual: nil) |> load_analysis()}
  end

  defp load_analysis(%{assigns: %{scope: scope, reviewer: reviewer}} = socket) do
    assign(socket,
      counts: Reviews.failure_mode_counts(scope, reviewer),
      notes_count: length(Reviews.bad_notes(scope, reviewer)),
      categorisation: Reviews.latest_categorisation(scope),
      link_source: link_source(scope, socket.assigns.queue_list, socket.assigns.sources),
      scope_form: to_form(%{"scope" => to_string(scope)}, as: :analyse)
    )
  end

  @impl true
  def handle_event("scope", %{"analyse" => %{"scope" => scope}}, socket) do
    {:noreply, push_patch(socket, to: ~p"/queues?#{%{scope: scope}}")}
  end

  def handle_event("categorise", _params, %{assigns: %{categorising: false}} = socket) do
    %{scope: scope, reviewer: reviewer, backend: backend} = socket.assigns

    {:noreply,
     socket
     |> assign(categorising: true)
     |> start_async(:categorise, fn -> Categoriser.run(scope, reviewer, backend) end)}
  end

  def handle_event("categorise", _params, socket), do: {:noreply, socket}

  def handle_event(
        "save_answer",
        %{"answer" => %{"text" => text}},
        %{assigns: %{manual: req}} = socket
      )
      when not is_nil(req) do
    case Categoriser.save_answer(req, text) do
      {:ok, run} ->
        {:noreply,
         socket
         |> assign(manual: nil)
         |> load_analysis()
         |> put_flash(:info, "Categorise suggested #{length(run.suggestions)} groups")}

      {:error, message} ->
        form = to_form(%{"text" => text}, as: :answer, errors: [text: {message, []}])
        {:noreply, assign(socket, answer_form: form)}
    end
  end

  def handle_event("save_answer", _params, socket), do: {:noreply, socket}

  def handle_event("cancel_manual", _params, socket), do: {:noreply, assign(socket, manual: nil)}

  def handle_event("accept", %{"suggestion" => %{"id" => id, "name" => name}}, socket) do
    with_suggestion(socket, id, fn s ->
      case Reviews.accept_suggestion(s, name) do
        {:ok, mode} -> {:info, "Added #{mode.name} to #{length(s.annotation_ids)} traces"}
        {:error, _} -> {:error, "Give the group a name first."}
      end
    end)
  end

  def handle_event("reject", %{"id" => id}, socket) do
    with_suggestion(socket, id, fn s ->
      {:ok, _} = Reviews.reject_suggestion(s)
      nil
    end)
  end

  def handle_event("merge", %{"merge" => %{"from" => from, "into" => into}}, socket) do
    with_suggestion(socket, from, fn from ->
      with_suggestion_value(socket, into, fn into ->
        {:ok, _} = Reviews.merge_suggestions(from, into)
        {:info, "Merged #{from.name} into #{into.name}"}
      end)
    end)
  end

  def handle_event("new_queue", _params, socket) do
    {:noreply, assign(socket, show_form: true, form: to_form(Reviews.change_queue(), as: :queue))}
  end

  def handle_event("cancel_queue", _params, socket),
    do: {:noreply, assign(socket, show_form: false)}

  def handle_event("create_queue", %{"queue" => params}, socket) do
    case Reviews.create_queue(Map.take(params, ~w(name description source_id))) do
      {:ok, queue} ->
        {:noreply,
         socket
         |> put_flash(:info, "Created #{queue.name}")
         |> assign(show_form: false, queue_list: [queue | socket.assigns.queue_list])
         |> stream_insert(:queues, %{queue: queue, total: 0, annotated: 0, bad: 0}, at: 0)}

      {:error, changeset} ->
        {:noreply, assign(socket, form: to_form(changeset, as: :queue))}
    end
  end

  @impl true
  def handle_async(:categorise, result, socket) do
    socket = socket |> assign(categorising: false) |> load_analysis()

    socket =
      case result do
        {:ok, {:ok, run}} ->
          put_flash(socket, :info, "Categorise suggested #{length(run.suggestions)} groups")

        {:ok, {:manual, request}} ->
          assign(socket,
            manual: request,
            answer_form: to_form(%{"text" => ""}, as: :answer)
          )

        {:ok, {:error, :no_notes}} ->
          put_flash(socket, :error, "No bad traces with notes here yet.")

        {:ok, {:error, message}} ->
          put_flash(socket, :error, "Categorise failed: #{message}")

        {:exit, reason} ->
          put_flash(socket, :error, "Categorise failed: #{inspect(reason)}")
      end

    {:noreply, socket}
  end

  # Only suggestions shown on the page (the open ones of the latest run) can be changed.
  # `fun` returns nil or a {kind, message} flash; the sidebar reloads afterwards.
  defp with_suggestion(socket, id, fun) do
    {:noreply,
     case with_suggestion_value(socket, id, fun) do
       nil -> load_analysis(socket)
       {kind, message} -> socket |> put_flash(kind, message) |> load_analysis()
     end}
  end

  defp with_suggestion_value(socket, id, fun) do
    suggestions = (socket.assigns.categorisation || %{suggestions: []}).suggestions

    case Enum.find(suggestions, &(to_string(&1.id) == id)) do
      nil -> {:error, "That suggestion has already been dealt with."}
      s -> fun.(s)
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} reviewer={@reviewer} return_to={~p"/queues"} active={:queues}>
      <div class="mx-auto grid max-w-6xl gap-6 lg:grid-cols-[minmax(0,1fr)_20rem]">
        <section id="queues-page" phx-hook=".QueueHotkeys">
          <div class="mb-4 flex items-center gap-3">
            <h1 class="text-lg font-semibold">Queues</h1>
            <span class="ml-auto hidden text-xs text-base-content/50 md:inline">
              <kbd>j</kbd>/<kbd>k</kbd> move · <kbd>enter</kbd> open · <kbd>?</kbd> keys
            </span>
            <button
              :if={!@show_form}
              type="button"
              id="new-queue-button"
              phx-click="new_queue"
              class="flex cursor-pointer items-center gap-1.5 rounded-field bg-primary px-3 py-1.5 text-sm font-medium text-primary-content transition hover:brightness-110"
            >
              <.icon name="hero-plus" class="size-4" /> New queue
            </button>
          </div>

          <.form
            :if={@show_form}
            for={@form}
            id="queue-form"
            phx-submit="create_queue"
            class="mb-4 rounded-box border border-base-300 bg-base-100 p-4"
          >
            <div class="grid gap-x-3 sm:grid-cols-2">
              <.input field={@form[:name]} type="text" label="Name" autofocus autocomplete="off" />
              <.input
                field={@form[:source_id]}
                type="select"
                label="Source (optional)"
                prompt="Any source"
                options={Enum.map(@sources, &{&1.name, &1.id})}
              />
            </div>
            <.input field={@form[:description]} type="textarea" label="Description" rows="2" />
            <div class="flex justify-end gap-2">
              <button
                type="button"
                phx-click="cancel_queue"
                class="cursor-pointer rounded-field px-3 py-1.5 text-sm transition hover:bg-base-200"
              >
                Cancel
              </button>
              <button
                type="submit"
                class="cursor-pointer rounded-field bg-primary px-3 py-1.5 text-sm font-medium text-primary-content transition hover:brightness-110"
              >
                Create queue
              </button>
            </div>
          </.form>

          <div id="queues" phx-update="stream" class="space-y-2">
            <div
              id="no-queues"
              class="hidden rounded-box border border-dashed border-base-300 p-10 text-center text-sm text-base-content/60 only:block"
            >
              No queues yet. Select traces on the
              <.link navigate={~p"/traces"} class="font-medium text-primary hover:underline">
                Traces page
              </.link>
              and add them to a queue, or create an empty one.
            </div>
            <div
              :for={{id, row} <- @streams.queues}
              id={id}
              data-queue
              class="rounded-box border border-base-300 bg-base-100 px-4 py-3 transition hover:border-base-content/20 hover:shadow-sm data-current:border-primary data-current:ring-2 data-current:ring-primary/30"
            >
              <.link
                navigate={~p"/queues/#{row.queue}"}
                class="flex items-center gap-2 font-medium hover:text-primary"
              >
                {row.queue.name}
                <.icon name="hero-chevron-right" class="ml-auto size-4 text-base-content/30" />
              </.link>
              <p :if={row.queue.description} class="mt-0.5 text-sm text-base-content/70">
                {row.queue.description}
              </p>
              <p class="mt-1 flex flex-wrap gap-x-2 text-sm text-base-content/60">
                <span>{row.total} {if row.total == 1, do: "trace", else: "traces"}</span>
                <span>·</span>
                <span>{row.annotated} annotated</span>
                <span>·</span>
                <span class={row.bad > 0 && "font-medium text-error"}>{row.bad} bad</span>
                <span>·</span>
                <span>updated {Format.local_date(row.queue.updated_at)}</span>
              </p>
              <div
                role="progressbar"
                aria-label="Annotated"
                aria-valuemin="0"
                aria-valuemax="100"
                aria-valuenow={progress(row)}
                class="mt-2 h-1.5 overflow-hidden rounded-full bg-base-200"
              >
                <div
                  class="h-full rounded-full bg-success transition-all"
                  style={"width: #{progress(row)}%"}
                >
                </div>
              </div>
            </div>
          </div>
        </section>

        <.analyse_sidebar
          scope={@scope}
          scope_form={@scope_form}
          queues={@queue_list}
          counts={@counts}
          notes_count={@notes_count}
          categorising={@categorising}
          manual?={@backend == Manual}
          manual={@manual}
          answer_form={@answer_form}
          categorisation={@categorisation}
          traces_link={&traces_link(@scope, @link_source, &1)}
        />
      </div>

      <TraceViewerWeb.Hotkeys.overlay keys={[
        {"j / k", "Next / previous queue"},
        {"enter", "Open"},
        {"?", "This list"}
      ]} />
    </Layouts.app>

    <script :type={Phoenix.LiveView.ColocatedHook} name=".QueueHotkeys">
      // j/k move a highlight over the queues, enter opens it, ? shows the keys.
      // Ignored while typing (except esc).
      export default {
        mounted() {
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

            const cards = [...this.el.querySelectorAll("#queues > [data-queue]")]
            const current = cards.findIndex((c) => c.hasAttribute("data-current"))

            if (e.key === "j" || e.key === "k") {
              if (cards.length === 0) return
              const next = Math.max(0, Math.min(cards.length - 1, current + (e.key === "j" ? 1 : -1)))
              cards.forEach((c, i) => c.toggleAttribute("data-current", i === next))
              cards[next].scrollIntoView({ block: "nearest" })
            } else if (e.key === "Enter" && current >= 0) {
              cards[current].querySelector("a").click()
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

  attr :scope, :any, required: true
  attr :scope_form, :any, required: true
  attr :queues, :list, required: true
  attr :counts, :map, required: true
  attr :notes_count, :integer, required: true
  attr :categorising, :boolean, required: true
  attr :manual?, :boolean, required: true
  attr :manual, :map, default: nil
  attr :answer_form, :any, default: nil
  attr :categorisation, :any, required: true
  attr :traces_link, :any, required: true

  defp analyse_sidebar(assigns) do
    ~H"""
    <aside id="analyse" class="space-y-5 lg:sticky lg:top-6 lg:self-start">
      <div class="rounded-box border border-base-300 bg-base-100 p-4">
        <h2 class="text-sm font-semibold">Analyse results</h2>
        <.form for={@scope_form} id="scope-form" phx-change="scope" class="mt-2">
          <.input
            field={@scope_form[:scope]}
            type="select"
            label="Queue"
            options={[{"All", "all"} | Enum.map(@queues, &{&1.name, &1.id})]}
          />
        </.form>
        <button
          type="button"
          id="categorise-button"
          phx-click="categorise"
          disabled={@categorising || @notes_count == 0}
          class="flex w-full cursor-pointer items-center justify-center gap-2 rounded-field bg-primary px-3 py-2 text-sm font-medium text-primary-content transition hover:brightness-110 disabled:cursor-not-allowed disabled:opacity-40"
        >
          <.icon
            name={if @categorising, do: "hero-arrow-path", else: "hero-sparkles"}
            class={["size-4", @categorising && "motion-safe:animate-spin"]}
          />
          {if @categorising, do: "Categorising…", else: "Categorise"}
        </button>
        <p id="notes-count" class="mt-1.5 text-xs text-base-content/60">
          <%= if @manual? do %>
            Builds a prompt from only the notes of {@notes_count} bad {pluralise(
              @notes_count,
              "trace"
            )}, never trace content, for you to paste into Claude yourself.
          <% else %>
            Sends only the notes of {@notes_count} bad {pluralise(@notes_count, "trace")} to <code class="whitespace-nowrap">claude -p</code>, never trace content.
          <% end %>
        </p>
      </div>

      <.manual_panel :if={@manual} manual={@manual} answer_form={@answer_form} />

      <div
        :if={@categorisation && @categorisation.suggestions != []}
        id="suggestions"
        class="rounded-box border border-base-300 bg-base-100 p-4"
      >
        <h2 class="text-sm font-semibold">Suggestions</h2>
        <p class="mt-0.5 text-xs text-base-content/60">
          Nothing changes until you accept. Edit the name to rename.
        </p>
        <div
          :for={s <- @categorisation.suggestions}
          id={"suggestion-#{s.id}"}
          class="mt-3 border-t border-base-200 pt-3"
        >
          <.form
            for={to_form(%{"id" => s.id, "name" => s.name}, as: :suggestion)}
            id={"accept-#{s.id}"}
            phx-submit="accept"
          >
            <input type="hidden" name="suggestion[id]" value={s.id} />
            <.input
              type="text"
              name="suggestion[name]"
              id={"suggestion-name-#{s.id}"}
              value={s.name}
              autocomplete="off"
            />
            <p :if={s.definition} class="-mt-1 text-xs text-base-content/70">{s.definition}</p>
            <p class="mt-1 text-xs text-base-content/50">
              {length(s.annotation_ids)} {if length(s.annotation_ids) == 1,
                do: "trace",
                else: "traces"}
            </p>
            <div class="mt-2 flex gap-1.5">
              <button
                type="submit"
                id={"accept-button-#{s.id}"}
                class="cursor-pointer rounded-field bg-success px-2.5 py-1 text-xs font-medium text-success-content transition hover:brightness-110"
              >
                Accept
              </button>
              <button
                type="button"
                id={"reject-#{s.id}"}
                phx-click="reject"
                phx-value-id={s.id}
                class="cursor-pointer rounded-field border border-base-300 px-2.5 py-1 text-xs transition hover:bg-base-200"
              >
                Reject
              </button>
            </div>
          </.form>
          <.form
            :if={length(@categorisation.suggestions) > 1}
            for={to_form(%{"from" => s.id, "into" => ""}, as: :merge)}
            id={"merge-#{s.id}"}
            phx-change="merge"
            class="mt-1"
          >
            <input type="hidden" name="merge[from]" value={s.id} />
            <.input
              type="select"
              name="merge[into]"
              id={"merge-into-#{s.id}"}
              value=""
              prompt="Merge into…"
              options={for o <- @categorisation.suggestions, o.id != s.id, do: {o.name, o.id}}
            />
          </.form>
        </div>
      </div>

      <div id="failure-mode-counts" class="rounded-box border border-base-300 bg-base-100 p-4">
        <h2 class="text-sm font-semibold">Failure modes</h2>
        <p
          :if={@counts.modes == [] and @counts.no_mode == 0}
          class="mt-2 text-sm text-base-content/60"
        >
          No failure modes tagged here yet.
        </p>
        <div class="mt-2 flex flex-wrap gap-1.5">
          <.link
            :for={%{mode: mode, count: count} <- @counts.modes}
            id={"mode-tag-#{mode.id}"}
            navigate={@traces_link.(mode.id)}
            title={mode.description}
            class="inline-flex items-center gap-1.5 rounded-full border border-base-300 px-2.5 py-1 text-sm transition hover:border-base-content/30 hover:bg-base-200"
          >
            {mode.name}
            <span class="rounded-full bg-base-200 px-1.5 text-xs font-medium tabular-nums">
              {count}
            </span>
          </.link>
          <.link
            :if={@counts.no_mode > 0}
            id="mode-tag-none"
            navigate={@traces_link.("none")}
            class="inline-flex items-center gap-1.5 rounded-full border border-dashed border-base-300 px-2.5 py-1 text-sm text-base-content/70 transition hover:border-base-content/30 hover:bg-base-200"
          >
            no mode yet
            <span class="rounded-full bg-base-200 px-1.5 text-xs font-medium tabular-nums">
              {@counts.no_mode}
            </span>
          </.link>
        </div>
      </div>
      <.export_menu filters={%TraceViewer.Traces.Filters{queue: if(@scope != :all, do: @scope)}} />
    </aside>
    """
  end

  attr :manual, :map, required: true
  attr :answer_form, :any, required: true

  defp manual_panel(assigns) do
    ~H"""
    <div id="manual-panel" class="rounded-box border border-primary/40 bg-base-100 p-4">
      <div class="flex items-center justify-between gap-2">
        <h2 class="text-sm font-semibold">Ask Claude yourself</h2>
        <button
          type="button"
          id="copy-prompt"
          phx-hook=".CopyPrompt"
          phx-update="ignore"
          data-target="manual-prompt"
          class="flex cursor-pointer items-center gap-1 rounded-field border border-base-300 px-2 py-1 text-xs transition hover:bg-base-200"
        >
          <.icon name="hero-clipboard-document" class="size-3.5" />
          <span data-label>Copy prompt</span>
        </button>
      </div>
      <p class="mt-0.5 text-xs text-base-content/60">
        1. Copy the prompt into Claude. 2. Paste its JSON answer below.
      </p>
      <pre
        id="manual-prompt"
        class="mt-2 max-h-56 overflow-auto whitespace-pre-wrap rounded-field bg-base-200 p-2 text-xs"
      >{@manual.prompt}</pre>
      <.form for={@answer_form} id="answer-form" phx-submit="save_answer" class="mt-3">
        <.input
          field={@answer_form[:text]}
          type="textarea"
          label="Paste Claude's JSON answer"
          rows="5"
          placeholder={~s([{"name": "...", "definition": "...", "annotation_ids": [1, 2]}])}
        />
        <div class="flex justify-end gap-1.5">
          <button
            type="button"
            id="cancel-manual"
            phx-click="cancel_manual"
            class="cursor-pointer rounded-field px-2.5 py-1 text-xs transition hover:bg-base-200"
          >
            Cancel
          </button>
          <button
            type="submit"
            id="use-answer"
            class="cursor-pointer rounded-field bg-primary px-2.5 py-1 text-xs font-medium text-primary-content transition hover:brightness-110"
          >
            Use answer
          </button>
        </div>
      </.form>
      <script :type={Phoenix.LiveView.ColocatedHook} name=".CopyPrompt">
        export default {
          mounted() {
            this.el.addEventListener("click", () => {
              const text = document.getElementById(this.el.dataset.target).textContent
              const label = this.el.querySelector("[data-label]")
              navigator.clipboard.writeText(text).then(
                () => { label.textContent = "Copied" },
                () => { label.textContent = "Copy failed" }
              )
              setTimeout(() => { label.textContent = "Copy prompt" }, 1500)
            })
          }
        }
      </script>
    </div>
    """
  end

  defp pluralise(1, word), do: word
  defp pluralise(_n, word), do: word <> "s"

  # The Traces page needs a source: the queue's own, or the only one there is.
  # Otherwise the page asks for one and keeps the mode and queue filters.
  defp link_source(scope, queues, sources) do
    case {Enum.find(queues, &(&1.id == scope)), sources} do
      {%{source_id: id}, _} when not is_nil(id) -> id
      {_, [only]} -> only.id
      _ -> nil
    end
  end

  defp traces_link(scope, source_id, mode) do
    filters = %Filters{
      source: source_id,
      mode: if(mode == "none", do: :none, else: mode),
      queue: if(scope != :all, do: scope)
    }

    ~p"/traces?#{Filters.to_params(filters)}"
  end

  defp progress(%{total: 0}), do: 0
  defp progress(%{total: total, annotated: annotated}), do: round(annotated * 100 / total)
end
