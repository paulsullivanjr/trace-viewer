defmodule TraceViewer.Traces do
  @moduledoc "Sources, traces and their events: what importers write."
  import Ecto.Query

  alias TraceViewer.Repo
  alias TraceViewer.Reviews.{Annotation, QueueItem}
  alias TraceViewer.Traces.{Event, Filters, Source, Trace}

  ## Sources

  @doc "Sources of the kinds enabled in config (`config :trace_viewer, :sources`)."
  def list_sources do
    kinds = Enum.filter(Keyword.keys(sources_config()), &enabled?/1)
    Repo.all(from s in Source, where: s.kind in ^kinds, order_by: s.name)
  end

  @doc "Whether this source kind is enabled in config."
  def enabled?(kind), do: get_in(sources_config(), [kind, :enabled]) == true

  @doc "The root folder configured for an enabled kind, or nil."
  def configured_root(kind) do
    if enabled?(kind), do: get_in(sources_config(), [kind, :root])
  end

  defp sources_config, do: Application.get_env(:trace_viewer, :sources, [])

  def get_source!(id), do: Repo.get!(Source, id)

  def create_source(attrs) do
    %Source{} |> Source.changeset(attrs) |> Repo.insert()
  end

  @doc "The source with this kind and root path, created if it doesn't exist yet."
  def get_or_create_source(%{kind: kind, root_path: root_path} = attrs) do
    case Repo.get_by(Source, kind: kind, root_path: root_path) do
      nil -> create_source(attrs)
      source -> {:ok, source}
    end
  end

  def mark_imported(%Source{} = source) do
    source |> Source.changeset(%{last_imported_at: DateTime.utc_now(:second)}) |> Repo.update()
  end

  ## Traces

  def get_trace!(id), do: Repo.get!(Trace, id)

  @doc """
  Inserts a trace, or updates it in place when the source already has one with
  the same `external_id`. The id is kept, so annotations and queues stay linked.
  """
  def upsert_trace(%Source{} = source, attrs) do
    %Trace{source_id: source.id}
    |> Trace.changeset(attrs)
    |> Repo.insert(
      on_conflict: {:replace_all_except, [:id, :source_id, :external_id, :inserted_at]},
      conflict_target: [:source_id, :external_id],
      returning: true
    )
  end

  @doc """
  Saves an imported trace and all its events in one transaction, so a failed
  import leaves the previous version untouched. Returns the reloaded trace.
  """
  def save_trace(%Source{} = source, attrs, events_attrs) do
    Repo.transact(fn ->
      with {:ok, trace} <- upsert_trace(source, attrs),
           {:ok, _count} <- replace_events(trace, events_attrs) do
        {:ok, get_trace!(trace.id)}
      end
    end)
  end

  ## Listing (the Traces page)

  @sorts %{
    newest: {:started_at, :desc},
    oldest: {:started_at, :asc},
    longest: {:duration_ms, :desc},
    costliest: {:cost_usd, :desc}
  }

  @doc """
  One page of traces for the filters (which must have a source), with the reviewer's
  verdict on each. Returns `{traces, next_cursor}`; the cursor is nil on the last page.

  Keyset pagination on (sort value, id); traces missing the sort value come last.
  Options: `:limit` (50), `:cursor`, `:now` (for the 7/30-day filters).
  """
  def list_traces(%Filters{source: source_id} = filters, reviewer, opts \\ [])
      when is_integer(source_id) do
    limit = Keyword.get(opts, :limit, 50)
    {field, dir} = @sorts[filters.sort]

    rows =
      filters
      |> filter_query(reviewer, opts)
      |> after_cursor(field, dir, opts[:cursor])
      |> order_by(^order(field, dir))
      |> limit(^(limit + 1))
      |> select_merge([annotation: a], %{verdict: a.verdict})
      |> Repo.all()

    case Enum.split(rows, limit) do
      {page, []} -> {page, nil}
      {page, _more} -> {page, cursor(List.last(page), field)}
    end
  end

  @doc "Counts for the header badges, under the same filters as `list_traces/3`."
  def trace_stats(%Filters{source: source_id} = filters, reviewer, opts \\ [])
      when is_integer(source_id) do
    filters
    |> filter_query(reviewer, opts)
    |> select([t, annotation: a], %{
      total: count(t.id),
      annotated: count(a.verdict),
      good: filter(count(t.id), a.verdict == ^:good),
      bad: filter(count(t.id), a.verdict == ^:bad)
    })
    |> Repo.one()
  end

  @doc "Every trace id matching the filters (all pages), in list order, for \"Select all\"."
  def list_trace_ids(%Filters{source: source_id} = filters, reviewer, opts \\ [])
      when is_integer(source_id) do
    {field, dir} = @sorts[filters.sort]

    filters
    |> filter_query(reviewer, opts)
    |> order_by(^order(field, dir))
    |> select([t], t.id)
    |> Repo.all()
  end

  @doc "The source's distinct project names, for the Project filter."
  def list_projects(source_id) do
    Repo.all(
      from t in Trace,
        where: t.source_id == ^source_id and not is_nil(t.project),
        distinct: true,
        order_by: t.project,
        select: t.project
    )
  end

  @doc "The source's distinct eval-run conditions, for the Condition filter."
  def list_conditions(source_id) do
    Repo.all(
      from t in Trace,
        where: t.source_id == ^source_id,
        where: not is_nil(fragment("?->>'condition'", t.metadata)),
        distinct: true,
        select: fragment("?->>'condition'", t.metadata)
    )
    |> Enum.sort()
  end

  @doc """
  Traces matching the filters, left-joined to the reviewer's annotation (named bindings
  `:trace` and `:annotation`). Unlike the listing functions, the source is optional.
  Option: `:now` (for the 7/30-day filters).
  """
  def filter_query(%Filters{} = filters, reviewer, opts \\ []) do
    now = Keyword.get(opts, :now) || DateTime.utc_now()

    # No reviewer name yet: match no annotations (names are never empty).
    from(t in Trace,
      as: :trace,
      left_join: a in Annotation,
      as: :annotation,
      on: a.trace_id == t.id and a.reviewer == ^(reviewer || "")
    )
    |> filter_source(filters.source)
    |> filter_status(filters.status)
    |> filter_project(filters.project)
    |> filter_dates(filters, now)
    |> filter_flags(filters.flags)
    |> filter_mode(filters.mode)
    |> filter_queue(filters.queue)
    |> filter_whose(filters.whose)
    |> filter_model(filters.model)
    |> filter_condition(filters.condition)
    |> search(filters.q)
  end

  defp filter_source(query, nil), do: query
  defp filter_source(query, source_id), do: where(query, [t], t.source_id == ^source_id)

  defp filter_whose(query, nil), do: query
  defp filter_whose(query, whose), do: where(query, [annotation: a], a.whose == ^whose)

  defp filter_model(query, nil), do: query
  defp filter_model(query, model), do: where(query, [t], t.model == ^model)

  # Eval runs keep their condition (e.g. "with skill" / "without") in metadata.
  defp filter_condition(query, nil), do: query

  defp filter_condition(query, condition),
    do: where(query, [t], fragment("?->>'condition'", t.metadata) == ^condition)

  # The reviewer's annotation has this failure mode; `:none` is bad with no mode yet.
  defp filter_mode(query, nil), do: query

  defp filter_mode(query, :none) do
    where(
      query,
      [annotation: a],
      a.verdict == :bad and
        not exists(
          from am in "annotation_failure_modes",
            where: am.annotation_id == parent_as(:annotation).id,
            select: 1
        )
    )
  end

  defp filter_mode(query, mode_id) do
    where(
      query,
      [annotation: a],
      exists(
        from am in "annotation_failure_modes",
          where: am.annotation_id == parent_as(:annotation).id and am.failure_mode_id == ^mode_id,
          select: 1
      )
    )
  end

  defp filter_queue(query, nil), do: query

  defp filter_queue(query, queue_id) do
    where(
      query,
      [t],
      exists(
        from i in QueueItem,
          where: i.queue_id == ^queue_id and i.trace_id == parent_as(:trace).id,
          select: 1
      )
    )
  end

  defp filter_status(query, nil), do: query
  defp filter_status(query, :annotated), do: where(query, [annotation: a], not is_nil(a.verdict))
  defp filter_status(query, :unannotated), do: where(query, [annotation: a], is_nil(a.verdict))
  defp filter_status(query, verdict), do: where(query, [annotation: a], a.verdict == ^verdict)

  defp filter_project(query, nil), do: query
  defp filter_project(query, project), do: where(query, [t], t.project == ^project)

  defp filter_dates(query, %{dates: :d7}, now), do: since(query, DateTime.add(now, -7, :day))
  defp filter_dates(query, %{dates: :d30}, now), do: since(query, DateTime.add(now, -30, :day))

  defp filter_dates(query, %{dates: :custom, from: from, to: to}, _now) do
    query = if from, do: since(query, local_midnight(from)), else: query
    if to, do: where(query, [t], t.started_at < ^local_midnight(Date.add(to, 1))), else: query
  end

  defp filter_dates(query, _filters, _now), do: query

  defp since(query, time), do: where(query, [t], t.started_at >= ^time)

  # Custom dates are days in the machine's local time, like the times shown on the page.
  defp local_midnight(date) do
    case :calendar.local_time_to_universal_time_dst({Date.to_erl(date), {0, 0, 0}}) do
      [utc | _] -> utc |> NaiveDateTime.from_erl!() |> DateTime.from_naive!("Etc/UTC")
      [] -> DateTime.new!(date, ~T[00:00:00])
    end
  end

  # Every chosen flag must be present.
  defp filter_flags(query, []), do: query

  defp filter_flags(query, flags) do
    where(query, [t], fragment("? @> ?::varchar[]", t.flags, ^Enum.map(flags, &Atom.to_string/1)))
  end

  # Title, any reviewer's note, or event content: full-text words (the expressions match
  # the GIN indexes), or the text anywhere, so identifiers and paths like home_live match.
  defp search(query, nil), do: query

  defp search(query, q) do
    like = "%" <> String.replace(q, ~w(\\ % _), &("\\" <> &1)) <> "%"

    notes =
      from a in Annotation,
        where: a.trace_id == parent_as(:trace).id,
        where:
          fragment(
            "to_tsvector('english', coalesce(?, '')) @@ websearch_to_tsquery('english', ?)",
            a.note,
            ^q
          ) or ilike(a.note, ^like)

    events =
      from e in Event,
        where: e.trace_id == parent_as(:trace).id,
        where:
          fragment(
            "to_tsvector('english', left(coalesce(?, ''), 100000)) @@ websearch_to_tsquery('english', ?)",
            e.content,
            ^q
          ) or fragment("left(?, 100000) ILIKE ?", e.content, ^like)

    where(
      query,
      [t],
      fragment(
        "to_tsvector('english', coalesce(?, '')) @@ websearch_to_tsquery('english', ?)",
        t.title,
        ^q
      ) or ilike(t.title, ^like) or exists(subquery(notes)) or exists(subquery(events))
    )
  end

  defp order(field, :desc), do: [desc_nulls_last: field, desc: :id]
  defp order(field, :asc), do: [asc_nulls_last: field, asc: :id]

  defp cursor(trace, field), do: {Map.fetch!(trace, field), trace.id}

  defp after_cursor(query, _field, _dir, nil), do: query

  # Rows without a value sort last, so from a nil cursor only other nil rows remain.
  defp after_cursor(query, field, :desc, {nil, id}),
    do: where(query, [t], is_nil(field(t, ^field)) and t.id < ^id)

  defp after_cursor(query, field, :asc, {nil, id}),
    do: where(query, [t], is_nil(field(t, ^field)) and t.id > ^id)

  defp after_cursor(query, field, :desc, {value, id}) do
    where(
      query,
      [t],
      field(t, ^field) < ^value or (field(t, ^field) == ^value and t.id < ^id) or
        is_nil(field(t, ^field))
    )
  end

  defp after_cursor(query, field, :asc, {value, id}) do
    where(
      query,
      [t],
      field(t, ^field) > ^value or (field(t, ^field) == ^value and t.id > ^id) or
        is_nil(field(t, ^field))
    )
  end

  ## Events

  def list_events(%Trace{id: trace_id}) do
    Repo.all(from e in Event, where: e.trace_id == ^trace_id, order_by: e.seq)
  end

  @doc """
  Turns a trace's flat, seq-ordered events into the nested shape the review screen
  shows: a list of `%{event, children, report}`.

  A subagent's own events become its `children` (recursively). Its report, the
  sibling `tool_result` with the same call id, moves into the block as `report`. A
  first child that only repeats the brief is dropped, since the block shows the brief.
  """
  def event_tree(events) do
    by_parent = Enum.group_by(events, & &1.parent_event_id)
    level(Map.get(by_parent, nil, []), by_parent)
  end

  defp level(events, by_parent) do
    reports =
      for %{kind: :subagent, call_id: id} <- events, id != nil, into: MapSet.new(), do: id

    {own_reports, shown} =
      Enum.split_with(events, &(&1.kind == :tool_result and MapSet.member?(reports, &1.call_id)))

    for event <- shown do
      children = Map.get(by_parent, event.id, [])

      %{
        event: event,
        children: children |> drop_brief(event) |> level(by_parent),
        report:
          if(event.kind == :subagent and event.call_id,
            do: Enum.find(own_reports, &(&1.call_id == event.call_id))
          )
      }
    end
  end

  defp drop_brief([%{kind: :user, content: text} | rest] = children, %{kind: :subagent} = parent) do
    if squash(text) == squash(parent.content), do: rest, else: children
  end

  defp drop_brief(children, _parent), do: children

  defp squash(nil), do: ""
  defp squash(text), do: text |> String.split() |> Enum.join(" ")

  @doc """
  Replaces all of a trace's events in one transaction and updates `event_count`.

  An event may give `parent_seq` (the `seq` of an earlier event) to nest under it.
  Returns `{:ok, count}`, or `{:error, changeset}` with nothing changed.
  """
  def replace_events(%Trace{} = trace, events_attrs) do
    Repo.transact(fn ->
      pins = pinned_seqs(trace)
      Repo.delete_all(from e in Event, where: e.trace_id == ^trace.id)

      result =
        events_attrs
        |> Enum.sort_by(& &1.seq)
        |> Enum.reduce_while({:ok, %{}}, fn attrs, {:ok, ids_by_seq} ->
          parent_id = Map.get(ids_by_seq, attrs[:parent_seq])

          %Event{trace_id: trace.id, parent_event_id: parent_id}
          |> Event.changeset(attrs)
          |> Repo.insert()
          |> case do
            {:ok, event} -> {:cont, {:ok, Map.put(ids_by_seq, event.seq, event.id)}}
            error -> {:halt, error}
          end
        end)

      with {:ok, ids_by_seq} <- result do
        count = map_size(ids_by_seq)
        Repo.update_all(from(t in Trace, where: t.id == ^trace.id), set: [event_count: count])
        repin(pins, ids_by_seq)
        {:ok, count}
      end
    end)
  end

  # A pinned first problem points at an event row, and the rows are replaced. Keep each
  # pin on the event at the same position (seq); earlier steps don't move when a session grows.
  defp pinned_seqs(trace) do
    Repo.all(
      from a in "annotations",
        join: e in Event,
        on: e.id == a.first_problem_event_id,
        where: e.trace_id == ^trace.id,
        select: {a.id, e.seq}
    )
  end

  defp repin(pins, ids_by_seq) do
    for {annotation_id, seq} <- pins do
      Repo.update_all(from(a in "annotations", where: a.id == ^annotation_id),
        set: [first_problem_event_id: Map.get(ids_by_seq, seq)]
      )
    end
  end
end
