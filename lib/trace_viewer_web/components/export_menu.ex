defmodule TraceViewerWeb.ExportMenu do
  @moduledoc """
  Download links for the page's current filters: annotations CSV, failure-mode counts
  CSV and traces JSONL (with an "Include messages" option). Plain GET downloads, so the
  browser saves the file itself.
  """
  use TraceViewerWeb, :verified_routes
  use Phoenix.Component
  import TraceViewerWeb.CoreComponents, only: [icon: 1]

  alias TraceViewer.Traces.Filters

  attr :filters, Filters, required: true
  attr :id, :string, default: "export-menu"

  def export_menu(assigns) do
    assigns = assign(assigns, :params, Filters.to_params(assigns.filters))

    ~H"""
    <section id={@id} class="rounded-box border border-base-300 bg-base-100 p-4 text-sm">
      <h2 class="mb-2 flex items-center gap-1.5 font-semibold">
        <.icon name="hero-arrow-down-tray" class="size-4 text-base-content/60" /> Export
      </h2>
      <div class="space-y-1.5">
        <a
          id={"#{@id}-annotations"}
          href={~p"/export/annotations.csv?#{@params}"}
          class={link_class()}
        >
          Annotations <span class="text-base-content/50">CSV</span>
        </a>
        <a
          id={"#{@id}-failure-modes"}
          href={~p"/export/failure-modes.csv?#{@params}"}
          class={link_class()}
        >
          Failure-mode counts <span class="text-base-content/50">CSV</span>
        </a>
        <form id={"#{@id}-traces"} action={~p"/export/traces.jsonl"} method="get">
          <input :for={{name, value} <- @params} type="hidden" name={name} value={value} />
          <div class="flex items-center gap-2">
            <button type="submit" class={[link_class(), "flex-1 text-left"]}>
              Traces <span class="text-base-content/50">JSONL</span>
            </button>
            <label class="flex cursor-pointer items-center gap-1 text-xs text-base-content/70">
              <input type="checkbox" name="messages" value="1" class="checkbox checkbox-xs" />
              Include messages
            </label>
          </div>
        </form>
      </div>
    </section>
    """
  end

  defp link_class,
    do:
      "block cursor-pointer rounded-field border border-base-300 px-3 py-1.5 transition hover:border-primary/60 hover:bg-base-200"
end
