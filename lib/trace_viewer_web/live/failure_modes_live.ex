defmodule TraceViewerWeb.FailureModesLive do
  @moduledoc """
  The Failure modes page: counts per mode for any scope (queue, source, project, dates)
  with each mode's share of bad traces, the bad rate with a 95% Wilson interval,
  breakdowns, a weekly trend, and rename / describe / merge / split. Every count links
  to the traces it counts. Counts are the current reviewer's.
  """
  use TraceViewerWeb, :live_view

  alias TraceViewer.{Analysis, Reviews, Traces}
  alias TraceViewer.Traces.Filters

  @dimensions [whose: "Whose", project: "Project", source: "Source", model: "Model", week: "Week"]
  @top_n 5
  @trend_weeks 12

  @impl true
  def mount(_params, _session, socket) do
    sources = Traces.list_sources()

    {:ok,
     assign(socket,
       page_title: "Failure modes",
       sources: sources,
       queues: Reviews.list_queues(),
       projects:
         sources |> Enum.flat_map(&Traces.list_projects(&1.id)) |> Enum.uniq() |> Enum.sort(),
       dimensions: @dimensions
     )}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    filters = Filters.parse(params)

    scope = %Filters{
      source: filters.source,
      queue: filters.queue,
      project: filters.project,
      dates: filters.dates,
      from: filters.from,
      to: filters.to
    }

    by = Enum.find(Keyword.keys(@dimensions), :whose, &(Atom.to_string(&1) == params["by"]))

    {:noreply,
     socket
     |> assign(scope: scope, by: by, manage_id: params["manage"])
     |> load()}
  end

  defp load(%{assigns: assigns} = socket) do
    rows = Analysis.rows(assigns.scope, assigns.reviewer)
    modes = Reviews.list_failure_modes()
    summary = Analysis.summary(rows)
    managed = Enum.find(modes, &(to_string(&1.id) == assigns.manage_id))

    assign(socket,
      modes: modes,
      mode_names: Map.new(modes, &{&1.id, &1.name}),
      summary: summary,
      unused_modes:
        Enum.reject(modes, fn m -> Enum.any?(summary.modes, &(&1.mode_id == m.id)) end),
      top_ids: summary.modes |> Enum.take(@top_n) |> Enum.map(& &1.mode_id),
      breakdown: Analysis.breakdown(rows, assigns.by),
      trend: Analysis.weekly_trend(rows, @top_n, @trend_weeks),
      scope_form: to_form(scope_params(assigns.scope), as: :scope),
      managed: managed,
      mode_form: managed && to_form(Reviews.change_failure_mode(managed)),
      merged_from: if(managed, do: Reviews.merged_from(managed), else: []),
      mode_traces: if(managed, do: Reviews.list_mode_traces(managed, assigns.reviewer), else: [])
    )
  end

  ## Events

  @impl true
  def handle_event("scope", %{"scope" => params}, socket) do
    scope = Filters.parse(params)
    {:noreply, push_patch(socket, to: page_path(socket.assigns, scope: scope))}
  end

  def handle_event("save_mode", %{"failure_mode" => attrs}, socket) do
    case Reviews.update_failure_mode(socket.assigns.managed, attrs) do
      {:ok, mode} ->
        {:noreply, socket |> put_flash(:info, "Saved #{mode.name}") |> load()}

      {:error, changeset} ->
        {:noreply, assign(socket, mode_form: to_form(changeset))}
    end
  end

  def handle_event("merge", %{"merge" => %{"into" => into_id}}, socket) do
    %{managed: from, modes: modes} = socket.assigns

    with %{} = into <- Enum.find(modes, &(to_string(&1.id) == into_id)),
         {:ok, _} <- Reviews.merge_failure_modes(from, into) do
      {:noreply,
       socket
       |> put_flash(:info, "Merged #{from.name} into #{into.name}")
       |> push_patch(to: page_path(socket.assigns, manage: into.id))}
    else
      _ -> {:noreply, put_flash(socket, :error, "Choose another mode to merge into.")}
    end
  end

  def handle_event("split", %{"split" => params}, socket) do
    %{managed: from, modes: modes, reviewer: reviewer} = socket.assigns
    trace_ids = Enum.flat_map(params["trace_ids"] || [], &parse_id/1)
    name = String.trim(params["new_name"] || "")

    target =
      if name != "",
        do: name,
        else: Enum.find(modes, &(to_string(&1.id) == params["into"]))

    cond do
      trace_ids == [] ->
        {:noreply, put_flash(socket, :error, "Tick the traces to move first.")}

      is_nil(target) ->
        {:noreply,
         put_flash(socket, :error, "Choose a mode to move them to, or type a new name.")}

      true ->
        case Reviews.split_failure_mode(from, trace_ids, reviewer, target) do
          {:ok, target} ->
            {:noreply,
             socket
             |> put_flash(:info, "Moved #{length(trace_ids)} from #{from.name} to #{target.name}")
             |> load()}

          {:error, _} ->
            {:noreply, put_flash(socket, :error, "Choose a different mode to move them to.")}
        end
    end
  end

  defp parse_id(value) do
    case Integer.parse(value) do
      {id, ""} -> [id]
      _ -> []
    end
  end

  ## Paths

  # This page's URL: the scope, the breakdown and the managed mode.
  defp page_path(assigns, changes) do
    scope = Keyword.get(changes, :scope, assigns.scope)
    by = Keyword.get(changes, :by, assigns.by)
    manage = Keyword.get(changes, :manage, assigns.manage_id)

    params =
      scope
      |> Filters.to_params()
      |> Map.put("by", if(by != :whose, do: Atom.to_string(by)))
      |> Map.put("manage", manage && to_string(manage))
      |> Map.reject(fn {_k, v} -> is_nil(v) end)

    ~p"/failure-modes?#{params}"
  end

  # The Traces page for bad traces in scope, narrowed by `changes` (Filters fields).
  defp traces_path(assigns, changes) do
    filters = struct(%{assigns.scope | status: :bad}, changes)
    filters = %{filters | source: filters.source || only_source(assigns.sources)}
    ~p"/traces?#{Filters.to_params(filters)}"
  end

  defp only_source([only]), do: only.id
  defp only_source(_), do: nil

  # The Filters fields that pick out one breakdown row.
  defp row_filters(:whose, key), do: %{whose: key}
  defp row_filters(:project, key), do: %{project: key}
  defp row_filters(:source, key), do: %{source: key}
  defp row_filters(:model, key), do: %{model: key}
  defp row_filters(:week, monday), do: week_filters(monday)

  defp week_filters(monday), do: %{dates: :custom, from: monday, to: Date.add(monday, 6)}

  defp scope_params(%Filters{} = scope) do
    %{
      "queue" => scope.queue && to_string(scope.queue),
      "source" => scope.source && to_string(scope.source),
      "project" => scope.project,
      "dates" => scope.dates && Filters.to_params(%Filters{dates: scope.dates})["dates"],
      "from" => scope.from && Date.to_iso8601(scope.from),
      "to" => scope.to && Date.to_iso8601(scope.to)
    }
  end

  ## Render

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      reviewer={@reviewer}
      return_to={~p"/failure-modes"}
      active={:failure_modes}
    >
      <div class="mx-auto max-w-6xl space-y-6">
        <div class="flex flex-wrap items-end justify-between gap-4">
          <div>
            <h1 class="text-lg font-semibold">Failure modes</h1>
            <p id="bad-rate" class="mt-1 text-sm text-base-content/70">
              <%= if @summary.rated == 0 do %>
                No traces rated good or bad in this scope yet.
              <% else %>
                <span class="font-medium text-error">Bad rate {pct(@summary.bad_rate)}</span>
                <span :if={@summary.rated >= 10}>
                  (95% CI {interval(@summary.interval)})
                </span>
                · {@summary.rated} rated · {@summary.bad} bad
              <% end %>
            </p>
          </div>
          <.scope_bar form={@scope_form} queues={@queues} sources={@sources} projects={@projects} />
        </div>

        <div class="grid gap-6 lg:grid-cols-[minmax(0,1fr)_22rem]">
          <div class="min-w-0 space-y-6">
            <.mode_list {assigns} />
            <.breakdown {assigns} />
            <.trend {assigns} />
          </div>
          <aside class="space-y-4 lg:sticky lg:top-4 lg:self-start">
            <.manage_panel :if={@managed} {assigns} />
            <div
              :if={!@managed}
              id="manage-hint"
              class="rounded-box border border-dashed border-base-300 p-6 text-center text-sm text-base-content/60"
            >
              Pick a mode's name to rename, describe, merge or split it.
            </div>
            <.export_menu filters={@scope} />
          </aside>
        </div>
      </div>
    </Layouts.app>
    """
  end

  attr :form, :any, required: true
  attr :queues, :list, required: true
  attr :sources, :list, required: true
  attr :projects, :list, required: true

  defp scope_bar(assigns) do
    ~H"""
    <.form
      for={@form}
      id="scope-form"
      phx-change="scope"
      class="flex flex-wrap items-end gap-2 [&_.fieldset]:mb-0"
    >
      <.input
        field={@form[:queue]}
        type="select"
        label="Queue"
        prompt="All queues"
        options={Enum.map(@queues, &{&1.name, &1.id})}
      />
      <.input
        field={@form[:source]}
        type="select"
        label="Source"
        prompt="All sources"
        options={Enum.map(@sources, &{&1.name, &1.id})}
      />
      <.input
        field={@form[:project]}
        type="select"
        label="Project"
        prompt="All projects"
        options={@projects}
      />
      <.input
        field={@form[:dates]}
        type="select"
        label="Dates"
        prompt="All time"
        options={[{"Last 7 days", "7d"}, {"Last 30 days", "30d"}, {"Custom", "custom"}]}
      />
      <%= if @form[:dates].value == "custom" do %>
        <.input field={@form[:from]} type="date" label="From" />
        <.input field={@form[:to]} type="date" label="To" />
      <% end %>
    </.form>
    """
  end

  defp mode_list(assigns) do
    ~H"""
    <section id="mode-list" class="rounded-box border border-base-300 bg-base-100">
      <h2 class="border-b border-base-200 px-4 py-3 text-sm font-semibold">
        Counts <span class="font-normal text-base-content/60">· share of bad traces</span>
      </h2>
      <p :if={@modes == []} class="px-4 py-6 text-sm text-base-content/60">
        No failure modes yet. Create them while reviewing a queue, or with Categorise on the <.link
          navigate={~p"/queues"}
          class="font-medium text-primary hover:underline"
        >Queues page</.link>.
      </p>
      <ul class="divide-y divide-base-200">
        <li
          :for={%{mode_id: id, count: count, share: share} <- @summary.modes}
          id={"mode-row-#{id}"}
          class={[
            "flex items-center gap-4 px-4 py-2.5",
            to_string(id) == @manage_id && "bg-base-200/60"
          ]}
        >
          <.mode_name page={assigns} id={id} />
          <div class="hidden h-1.5 w-32 overflow-hidden rounded-full bg-base-200 sm:block">
            <div class="h-full rounded-full bg-error/70" style={"width: #{round(share * 100)}%"}>
            </div>
          </div>
          <span class="w-10 text-right text-xs tabular-nums text-base-content/60">{pct(share)}</span>
          <.link
            id={"mode-count-#{id}"}
            navigate={traces_path(assigns, %{mode: id})}
            class="w-10 rounded-full bg-base-200 px-2 py-0.5 text-center text-sm font-medium tabular-nums transition hover:bg-base-300"
          >
            {count}
          </.link>
        </li>
        <li :if={@summary.no_mode > 0} id="mode-row-none" class="flex items-center gap-4 px-4 py-2.5">
          <span class="flex-1 text-sm italic text-base-content/60">Bad, no mode yet</span>
          <span class="w-10 text-right text-xs tabular-nums text-base-content/60">
            {pct(@summary.no_mode / @summary.bad)}
          </span>
          <.link
            id="mode-count-none"
            navigate={traces_path(assigns, %{mode: :none})}
            class="w-10 rounded-full border border-dashed border-base-300 px-2 py-0.5 text-center text-sm font-medium tabular-nums transition hover:bg-base-200"
          >
            {@summary.no_mode}
          </.link>
        </li>
        <li
          :for={mode <- @unused_modes}
          id={"mode-row-#{mode.id}"}
          class={[
            "flex items-center gap-4 px-4 py-2.5",
            to_string(mode.id) == @manage_id && "bg-base-200/60"
          ]}
        >
          <.mode_name page={assigns} id={mode.id} />
          <span class="w-10 text-center text-sm tabular-nums text-base-content/40">0</span>
        </li>
      </ul>
    </section>
    """
  end

  attr :page, :map, required: true, doc: "the page's assigns"
  attr :id, :integer, required: true

  defp mode_name(%{page: page, id: id} = assigns) do
    assigns = assign(assigns, mode: Enum.find(page.modes, &(&1.id == id)))

    ~H"""
    <div class="min-w-0 flex-1">
      <.link
        id={"manage-#{@id}"}
        patch={page_path(@page, manage: @id)}
        class="text-sm font-medium hover:text-primary hover:underline"
      >
        {@mode.name}
      </.link>
      <p :if={@mode.description} class="truncate text-xs text-base-content/60">
        {@mode.description}
      </p>
    </div>
    """
  end

  defp breakdown(assigns) do
    ~H"""
    <section id="breakdown" class="rounded-box border border-base-300 bg-base-100">
      <div class="flex flex-wrap items-center gap-1 border-b border-base-200 px-4 py-2">
        <h2 class="mr-3 text-sm font-semibold">Breakdown</h2>
        <.link
          :for={{key, label} <- @dimensions}
          id={"breakdown-tab-#{key}"}
          patch={page_path(assigns, by: key)}
          class={[
            "rounded-field px-2.5 py-1 text-sm transition",
            if(@by == key,
              do: "bg-base-200 font-medium",
              else: "text-base-content/60 hover:bg-base-200/60"
            )
          ]}
        >
          {label}
        </.link>
      </div>
      <div class="overflow-x-auto">
        <table class="w-full text-sm">
          <thead class="text-left text-xs text-base-content/60">
            <tr>
              <th class="px-4 py-2 font-medium">{@dimensions[@by]}</th>
              <th class="px-2 py-2 text-right font-medium">Rated</th>
              <th class="px-2 py-2 text-right font-medium">Bad</th>
              <th class="px-2 py-2 text-right font-medium">Bad rate</th>
              <th :for={id <- @top_ids} class="max-w-28 truncate px-2 py-2 text-right font-medium">
                {@mode_names[id]}
              </th>
            </tr>
          </thead>
          <tbody class="divide-y divide-base-200">
            <tr :if={@breakdown == []}>
              <td colspan={4 + length(@top_ids)} class="px-4 py-4 text-base-content/60">
                Nothing rated in this scope.
              </td>
            </tr>
            <tr :for={{row, i} <- Enum.with_index(@breakdown)} id={"breakdown-row-#{i}"}>
              <td class="px-4 py-2">{row_label(@by, row.key, @sources)}</td>
              <td class="px-2 py-2 text-right tabular-nums text-base-content/70">{row.rated}</td>
              <td class="px-2 py-2 text-right tabular-nums">
                <.count_link
                  count={row.bad}
                  href={row.key && traces_path(assigns, row_filters(@by, row.key))}
                />
              </td>
              <td class="px-2 py-2 text-right tabular-nums text-base-content/70">
                {pct(row.bad / row.rated)}
              </td>
              <td :for={id <- @top_ids} class="px-2 py-2 text-right tabular-nums">
                <.count_link
                  count={Map.get(row.modes, id, 0)}
                  href={
                    row.key && traces_path(assigns, Map.put(row_filters(@by, row.key), :mode, id))
                  }
                />
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </section>
    """
  end

  attr :count, :integer, required: true
  attr :href, :string, default: nil

  defp count_link(assigns) do
    ~H"""
    <%= cond do %>
      <% @count == 0 -> %>
        <span class="text-base-content/30">0</span>
      <% @href -> %>
        <.link navigate={@href} class="font-medium text-primary hover:underline">{@count}</.link>
      <% true -> %>
        {@count}
    <% end %>
    """
  end

  defp trend(assigns) do
    assigns =
      assign(assigns, max: Enum.max(Enum.flat_map(assigns.trend.modes, & &1.counts), fn -> 0 end))

    ~H"""
    <section id="trend" class="rounded-box border border-base-300 bg-base-100">
      <h2 class="border-b border-base-200 px-4 py-3 text-sm font-semibold">
        Weekly trend
        <span class="font-normal text-base-content/60">· top modes, bad traces per week</span>
      </h2>
      <p :if={@trend.modes == []} class="px-4 py-4 text-sm text-base-content/60">
        No dated bad traces with a failure mode in this scope yet.
      </p>
      <div :if={@trend.modes != []} class="overflow-x-auto px-4 py-3">
        <table class="text-xs">
          <thead>
            <tr class="text-base-content/60">
              <th></th>
              <th :for={w <- @trend.weeks} class="px-0.5 pb-1 font-normal whitespace-nowrap">
                {Calendar.strftime(w, "%-d %b")}
              </th>
            </tr>
          </thead>
          <tbody>
            <tr :for={m <- @trend.modes} id={"trend-#{m.mode_id}"}>
              <td class="max-w-40 truncate pr-3 text-sm">{@mode_names[m.mode_id]}</td>
              <td :for={{n, w} <- Enum.zip(m.counts, @trend.weeks)} class="p-0.5">
                <.link
                  :if={n > 0}
                  navigate={traces_path(assigns, Map.put(week_filters(w), :mode, m.mode_id))}
                  class="flex size-9 items-center justify-center rounded font-medium tabular-nums text-error-content transition hover:ring-2 hover:ring-error/40"
                  style={"background-color: color-mix(in oklab, var(--color-error) #{shade(n, @max)}%, transparent)"}
                >
                  {n}
                </.link>
                <span
                  :if={n == 0}
                  class="flex size-9 items-center justify-center rounded bg-base-200/60 text-base-content/30"
                >
                  ·
                </span>
              </td>
            </tr>
            <tr class="text-base-content/60">
              <td class="pt-1 pr-3">bad / rated</td>
              <td
                :for={{bad, rated} <- Enum.zip(@trend.bad, @trend.rated)}
                class="pt-1 text-center tabular-nums whitespace-nowrap"
              >
                {bad}/{rated}
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </section>
    """
  end

  defp manage_panel(assigns) do
    ~H"""
    <div id="manage-panel" class="space-y-4 rounded-box border border-base-300 bg-base-100 p-4">
      <div class="flex items-center justify-between">
        <h2 class="text-sm font-semibold">Manage {@managed.name}</h2>
        <.link
          patch={page_path(assigns, manage: nil)}
          class="text-base-content/50 hover:text-base-content"
          title="Close"
        >
          <.icon name="hero-x-mark" class="size-4" />
        </.link>
      </div>

      <.form for={@mode_form} id="mode-form" phx-submit="save_mode">
        <.input field={@mode_form[:name]} type="text" label="Name" autocomplete="off" />
        <.input field={@mode_form[:description]} type="textarea" label="Description" rows="2" />
        <button
          type="submit"
          class="cursor-pointer rounded-field bg-primary px-3 py-1.5 text-sm font-medium text-primary-content transition hover:brightness-110"
        >
          Save
        </button>
      </.form>

      <p :if={@merged_from != []} id="merged-from" class="text-xs text-base-content/60">
        Merged from: {Enum.map_join(@merged_from, ", ", & &1.name)}
      </p>

      <.form
        :if={length(@modes) > 1}
        for={to_form(%{"into" => ""}, as: :merge)}
        id="merge-form"
        phx-submit="merge"
        class="border-t border-base-200 pt-4"
      >
        <.input
          type="select"
          name="merge[into]"
          id="merge-into"
          value=""
          label={"Merge #{@managed.name} into"}
          prompt="Choose a mode…"
          options={for m <- @modes, m.id != @managed.id, do: {m.name, m.id}}
        />
        <button
          type="submit"
          data-confirm={"Merge #{@managed.name} into the chosen mode? Its tags move there and it leaves the list."}
          class="cursor-pointer rounded-field border border-base-300 px-3 py-1.5 text-sm transition hover:bg-base-200"
        >
          Merge
        </button>
      </.form>

      <.form
        for={to_form(%{}, as: :split)}
        id="split-form"
        phx-submit="split"
        class="border-t border-base-200 pt-4"
      >
        <p class="mb-2 text-sm font-medium">Split: move traces to another mode</p>
        <p :if={@mode_traces == []} class="text-sm text-base-content/60">
          None of your annotations have this mode.
        </p>
        <div :if={@mode_traces != []} class="max-h-64 space-y-1 overflow-y-auto">
          <label
            :for={t <- @mode_traces}
            class="flex cursor-pointer items-start gap-2 rounded-field px-1 py-1 text-sm hover:bg-base-200"
          >
            <input
              type="checkbox"
              name="split[trace_ids][]"
              value={t.id}
              id={"split-trace-#{t.id}"}
              class="checkbox checkbox-sm mt-0.5"
            />
            <span class="min-w-0">
              <span class="line-clamp-2">{t.title || t.external_id}</span>
              <span class="text-xs text-base-content/50">{t.project}</span>
            </span>
          </label>
        </div>
        <div :if={@mode_traces != []} class="mt-3">
          <.input
            type="select"
            name="split[into]"
            id="split-into"
            value=""
            label="Move to"
            prompt="Choose a mode…"
            options={for m <- @modes, m.id != @managed.id, do: {m.name, m.id}}
          />
          <.input
            type="text"
            name="split[new_name]"
            id="split-new-name"
            value=""
            label="…or a new mode"
            autocomplete="off"
          />
          <button
            type="submit"
            class="cursor-pointer rounded-field border border-base-300 px-3 py-1.5 text-sm transition hover:bg-base-200"
          >
            Move selected
          </button>
        </div>
      </.form>
    </div>
    """
  end

  ## Formatting

  defp pct(nil), do: "–"
  defp pct(rate), do: "#{round(rate * 100)}%"

  defp interval({low, high}), do: "#{round(low * 100)}–#{round(high * 100)}%"

  defp shade(n, max), do: 25 + round(75 * n / max(max, 1))

  defp row_label(_by, nil, _sources), do: "(none)"
  defp row_label(:week, monday, _sources), do: "Week of #{Calendar.strftime(monday, "%-d %b %Y")}"

  defp row_label(:source, id, sources),
    do: Enum.find_value(sources, "##{id}", &(&1.id == id && &1.name))

  defp row_label(:whose, whose, _sources),
    do: whose |> Atom.to_string() |> String.replace("_", " ") |> String.capitalize()

  defp row_label(_by, key, _sources), do: key
end
