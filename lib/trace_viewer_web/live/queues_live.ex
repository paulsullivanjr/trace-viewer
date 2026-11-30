defmodule TraceViewerWeb.QueuesLive do
  @moduledoc """
  The Queues page: every annotation queue with its size, the current reviewer's
  progress and bad count. Opening a queue (the review screen) comes in step 5; the
  Analyse / Categorise sidebar in step 8.
  """
  use TraceViewerWeb, :live_view

  alias TraceViewer.{Reviews, Traces}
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
       form: to_form(Reviews.change_queue(), as: :queue)
     )
     |> stream_configure(:queues, dom_id: &"queues-#{&1.queue.id}")
     |> stream(:queues, queues)}
  end

  @impl true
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
         |> assign(show_form: false)
         |> stream_insert(:queues, %{queue: queue, total: 0, annotated: 0, bad: 0}, at: 0)}

      {:error, changeset} ->
        {:noreply, assign(socket, form: to_form(changeset, as: :queue))}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} reviewer={@reviewer} return_to={~p"/queues"} active={:queues}>
      <div class="mx-auto max-w-4xl">
        <div class="mb-4 flex items-center justify-between">
          <h1 class="text-lg font-semibold">Queues</h1>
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
            class="rounded-box border border-base-300 bg-base-100 px-4 py-3 transition hover:border-base-content/20 hover:shadow-sm"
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
      </div>
    </Layouts.app>
    """
  end

  defp progress(%{total: 0}), do: 0
  defp progress(%{total: total, annotated: annotated}), do: round(annotated * 100 / total)
end
