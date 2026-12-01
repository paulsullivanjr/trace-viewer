defmodule TraceViewer.Reviews do
  @moduledoc "Queues, annotations, failure modes and categorisation runs."
  import Ecto.Query

  alias TraceViewer.Repo
  alias TraceViewer.Traces.{Event, Trace}

  alias TraceViewer.Reviews.{
    Annotation,
    Categorisation,
    CategorisationSuggestion,
    FailureMode,
    Queue,
    QueueItem
  }

  ## Queues

  def list_queues, do: Repo.all(from q in Queue, order_by: [desc: q.updated_at, desc: q.id])

  @doc "Queues a trace from this source can go into: the source's own, plus any with no source."
  def list_queues(source_id) do
    Repo.all(
      from q in Queue,
        where: q.source_id == ^source_id or is_nil(q.source_id),
        order_by: [desc: q.updated_at, desc: q.id]
    )
  end

  @doc """
  Every queue with its size and the reviewer's progress:
  `%{queue: queue, total: n, annotated: n, bad: n}`, most recently updated first.
  """
  def list_queues_with_counts(reviewer) do
    Repo.all(
      from q in Queue,
        left_join: i in QueueItem,
        on: i.queue_id == q.id,
        left_join: a in Annotation,
        on: a.trace_id == i.trace_id and a.reviewer == ^(reviewer || ""),
        group_by: q.id,
        order_by: [desc: q.updated_at, desc: q.id],
        select: %{
          queue: q,
          total: count(i.id),
          annotated: count(a.verdict),
          bad: filter(count(a.id), a.verdict == ^:bad)
        }
    )
  end

  def get_queue!(id), do: Repo.get!(Queue, id)
  def get_queue(id), do: Repo.get(Queue, id)

  @doc "A changeset for the new-queue form."
  def change_queue(attrs \\ %{}), do: Queue.changeset(%Queue{}, attrs)

  def create_queue(attrs) do
    %Queue{} |> Queue.changeset(attrs) |> Repo.insert()
  end

  @doc """
  Appends traces to the end of a queue, skipping any already in it.
  Returns `{:ok, number_added}`.
  """
  def add_traces_to_queue(%Queue{} = queue, trace_ids) do
    Repo.transact(fn ->
      existing =
        Repo.all(from i in QueueItem, where: i.queue_id == ^queue.id, select: i.trace_id)

      last =
        Repo.one(from i in QueueItem, where: i.queue_id == ^queue.id, select: max(i.position)) ||
          0

      rows =
        (Enum.uniq(trace_ids) -- existing)
        |> Enum.with_index(last + 1)
        |> Enum.map(fn {trace_id, pos} ->
          %{queue_id: queue.id, trace_id: trace_id, position: pos}
        end)

      {count, _} = Repo.insert_all(QueueItem, rows, on_conflict: :nothing)

      Repo.update_all(from(q in Queue, where: q.id == ^queue.id),
        set: [updated_at: DateTime.utc_now(:second)]
      )

      {:ok, count}
    end)
  end

  @doc "The queue's traces in queue order."
  def list_queue_traces(%Queue{id: queue_id}) do
    Repo.all(
      from t in Trace,
        join: i in QueueItem,
        on: i.trace_id == t.id,
        where: i.queue_id == ^queue_id,
        order_by: i.position
    )
  end

  @doc "The queue's traces in queue order, each with the reviewer's `verdict`."
  def list_queue_traces(%Queue{id: queue_id}, reviewer) do
    Repo.all(
      from t in Trace,
        join: i in QueueItem,
        on: i.trace_id == t.id,
        left_join: a in Annotation,
        on: a.trace_id == t.id and a.reviewer == ^(reviewer || ""),
        where: i.queue_id == ^queue_id,
        order_by: i.position,
        select_merge: %{verdict: a.verdict}
    )
  end

  ## Annotations

  def get_annotation(_trace_id, nil), do: nil

  def get_annotation(trace_id, reviewer) do
    Annotation
    |> Repo.get_by(trace_id: trace_id, reviewer: reviewer)
    |> Repo.preload([:failure_modes, :first_problem_event])
  end

  @doc "Creates or updates the one annotation this reviewer has on this trace."
  def save_annotation(%Trace{id: trace_id}, reviewer, attrs) do
    (Repo.get_by(Annotation, trace_id: trace_id, reviewer: reviewer) ||
       %Annotation{trace_id: trace_id, reviewer: reviewer})
    |> Annotation.changeset(attrs)
    |> Repo.insert_or_update()
  end

  @doc "Sets exactly these failure modes on the annotation."
  def set_failure_modes(%Annotation{} = annotation, failure_mode_ids) do
    modes = Repo.all(from m in FailureMode, where: m.id in ^failure_mode_ids)

    annotation
    |> Repo.preload(:failure_modes, force: true)
    |> Ecto.Changeset.change()
    |> Ecto.Changeset.put_assoc(:failure_modes, modes)
    |> Repo.update()
  end

  @doc "Adds or removes one failure mode on the reviewer's annotation, creating it if needed."
  def toggle_failure_mode(%Trace{} = trace, reviewer, mode_id) do
    # Saving no changes returns the existing annotation, or creates an empty one.
    with {:ok, annotation} <- save_annotation(trace, reviewer, %{}) do
      annotation = Repo.preload(annotation, :failure_modes)
      ids = Enum.map(annotation.failure_modes, & &1.id)
      ids = if mode_id in ids, do: List.delete(ids, mode_id), else: ids ++ [mode_id]
      set_failure_modes(annotation, ids)
    end
  end

  @doc """
  Pins one of the trace's events as the first problem; pinning the pinned event unpins it.
  Returns `{:error, :not_found}` for an event from another trace.
  """
  def toggle_first_problem(%Trace{id: trace_id} = trace, reviewer, event_id) do
    if Repo.exists?(from e in Event, where: e.id == ^event_id and e.trace_id == ^trace_id) do
      current = Repo.get_by(Annotation, trace_id: trace_id, reviewer: reviewer)
      pinned = current && current.first_problem_event_id

      save_annotation(trace, reviewer, %{
        first_problem_event_id: unless(pinned == event_id, do: event_id)
      })
    else
      {:error, :not_found}
    end
  end

  @doc "The \"whose problem\" choices for a source kind."
  def whose_options(kind) when kind in [:harness, :eval_runs], do: [:model, :harness, :task]
  def whose_options(_kind), do: [:claude_work, :claude_review_missed, :not_claude]

  @doc "The next whose value for `w`: none, then each option in turn, then none again."
  def next_whose(kind, current) do
    options = whose_options(kind)

    case Enum.find_index(options, &(&1 == current)) do
      nil -> List.first(options)
      i -> Enum.at(options, i + 1)
    end
  end

  ## Moving through a queue

  @doc "The trace after (`:next`) or before (`:prev`) the current one; nil at the ends."
  def neighbour(traces, current_id, direction) do
    case Enum.find_index(traces, &(&1.id == current_id)) do
      nil -> nil
      0 when direction == :prev -> nil
      i -> Enum.at(traces, if(direction == :next, do: i + 1, else: i - 1))
    end
  end

  @doc "The next trace with no verdict after the current one, wrapping round; nil if none."
  def next_unannotated(traces, current_id) do
    {before, rest} = Enum.split_while(traces, &(&1.id != current_id))
    Enum.find(Enum.drop(rest, 1) ++ before, &is_nil(&1.verdict))
  end

  ## Failure modes

  @doc "Failure modes that haven't been merged into another."
  def list_failure_modes do
    Repo.all(from m in FailureMode, where: is_nil(m.merged_into_id), order_by: m.id)
  end

  def get_failure_mode(id), do: Repo.get(FailureMode, id)

  def create_failure_mode(attrs) do
    %FailureMode{} |> FailureMode.changeset(attrs) |> Repo.insert()
  end

  @doc "A changeset for the rename / describe form."
  def change_failure_mode(%FailureMode{} = mode, attrs \\ %{}),
    do: FailureMode.changeset(mode, attrs)

  @doc "Renames or describes a mode."
  def update_failure_mode(%FailureMode{} = mode, attrs) do
    mode |> FailureMode.changeset(attrs) |> Repo.update()
  end

  @doc "Modes merged into this one (directly), by name."
  def merged_from(%FailureMode{id: id}) do
    Repo.all(from m in FailureMode, where: m.merged_into_id == ^id, order_by: m.name)
  end

  @doc """
  Merges `from` into `into`: every annotation tagged `from` is also tagged `into`, and
  `from` (and anything merged into it before) points at `into`. The old tag rows stay
  as history; merged modes drop out of lists and counts.
  """
  def merge_failure_modes(%FailureMode{} = from, %FailureMode{} = into) do
    if from.id == into.id or into.merged_into_id != nil do
      {:error, :invalid_merge}
    else
      Repo.transact(fn ->
        tag_mode(
          from(am in "annotation_failure_modes", where: am.failure_mode_id == ^from.id),
          into
        )

        Repo.update_all(from(m in FailureMode, where: m.merged_into_id == ^from.id),
          set: [merged_into_id: into.id]
        )

        from |> Ecto.Changeset.change(merged_into_id: into.id) |> Repo.update()
      end)
    end
  end

  @doc """
  Splits a mode: on the reviewer's annotations of these traces, swaps `from` for
  `target` (an existing mode, or a name to find or create). Returns `{:ok, target}`.
  """
  def split_failure_mode(%FailureMode{} = from, trace_ids, reviewer, target) do
    Repo.transact(fn ->
      with {:ok, target} <- split_target(target),
           :ok <- if(target.id == from.id, do: {:error, :same_mode}, else: :ok) do
        tagged =
          from am in "annotation_failure_modes",
            join: a in Annotation,
            on: a.id == am.annotation_id,
            where:
              am.failure_mode_id == ^from.id and a.reviewer == ^reviewer and
                a.trace_id in ^trace_ids

        tag_mode(tagged, target)
        Repo.delete_all(tagged)
        {:ok, target}
      end
    end)
  end

  defp split_target(%FailureMode{} = mode), do: {:ok, mode}
  defp split_target(name) when is_binary(name), do: find_or_create_mode(String.trim(name), nil)

  # Tags `mode` on every annotation in the `annotation_failure_modes` query.
  defp tag_mode(tag_rows, mode) do
    rows = select(tag_rows, [am], %{annotation_id: am.annotation_id, failure_mode_id: ^mode.id})
    Repo.insert_all("annotation_failure_modes", rows, on_conflict: :nothing)
  end

  @doc "Traces whose annotation by this reviewer has the mode, newest first."
  def list_mode_traces(%FailureMode{id: id}, reviewer) do
    Repo.all(
      from t in Trace,
        join: a in Annotation,
        on: a.trace_id == t.id and a.reviewer == ^(reviewer || ""),
        join: am in "annotation_failure_modes",
        on: am.annotation_id == a.id and am.failure_mode_id == ^id,
        order_by: [desc_nulls_last: t.started_at, desc: t.id]
    )
  end

  ## Categorisations

  @doc "Starts a categorisation run (status `:running`, run now)."
  def create_categorisation(attrs) do
    %Categorisation{run_at: DateTime.utc_now(:second), status: :running}
    |> Categorisation.changeset(attrs)
    |> Repo.insert()
  end

  def add_suggestion(%Categorisation{id: id}, attrs) do
    %CategorisationSuggestion{categorisation_id: id}
    |> CategorisationSuggestion.changeset(attrs)
    |> Repo.insert()
  end

  def update_categorisation(%Categorisation{} = run, attrs) do
    run |> Categorisation.changeset(attrs) |> Repo.update()
  end

  @doc """
  The last finished run for a scope (a queue id or `:all`), with only the suggestions
  not yet accepted or rejected. Nil if there is no run.
  """
  def latest_categorisation(scope) do
    open = from s in CategorisationSuggestion, where: is_nil(s.accepted), order_by: s.id

    from(c in Categorisation, where: c.status == :done, order_by: [desc: c.id], limit: 1)
    |> where_scope(scope)
    |> Repo.one()
    |> Repo.preload(suggestions: open)
  end

  defp where_scope(query, :all), do: where(query, [c], is_nil(c.queue_id))
  defp where_scope(query, queue_id), do: where(query, [c], c.queue_id == ^queue_id)

  @doc """
  Accepts a suggestion as a failure mode called `name` (an existing mode with that
  name is reused) and tags it on the suggestion's annotations, keeping their other tags.
  """
  def accept_suggestion(%CategorisationSuggestion{} = s, name) do
    name = String.trim(name || "")

    Repo.transact(fn ->
      with {:ok, mode} <- find_or_create_mode(name, s.definition),
           {:ok, _} <- s |> Ecto.Changeset.change(accepted: true, name: name) |> Repo.update() do
        rows = Enum.map(s.annotation_ids, &%{annotation_id: &1, failure_mode_id: mode.id})
        Repo.insert_all("annotation_failure_modes", rows, on_conflict: :nothing)
        {:ok, mode}
      end
    end)
  end

  defp find_or_create_mode("", _definition), do: {:error, :blank_name}

  defp find_or_create_mode(name, definition) do
    case Repo.get_by(FailureMode, name: name) do
      nil -> create_failure_mode(%{name: name, description: definition})
      %{description: blank} = mode when blank in [nil, ""] -> describe(mode, definition)
      mode -> {:ok, mode}
    end
  end

  # An existing mode without a description takes the suggestion's definition.
  defp describe(mode, definition) when definition in [nil, ""], do: {:ok, mode}
  defp describe(mode, definition), do: update_failure_mode(mode, %{description: definition})

  def reject_suggestion(%CategorisationSuggestion{} = s) do
    s |> Ecto.Changeset.change(accepted: false) |> Repo.update()
  end

  @doc "Moves `from`'s annotations into `into` and rejects `from`. Nothing is tagged yet."
  def merge_suggestions(%CategorisationSuggestion{} = from, %CategorisationSuggestion{} = into) do
    Repo.transact(fn ->
      with {:ok, _} <- reject_suggestion(from) do
        into
        |> Ecto.Changeset.change(
          annotation_ids: Enum.uniq(into.annotation_ids ++ from.annotation_ids)
        )
        |> Repo.update()
      end
    end)
  end

  def get_suggestion!(id), do: Repo.get!(CategorisationSuggestion, id)

  ## Analysing results

  @doc """
  Failure-mode counts over the reviewer's bad annotations in scope (a queue id or `:all`),
  the same rule as the Failure modes page:
  `%{modes: [%{mode: mode, count: n}], no_mode: n}`, most first. `no_mode` counts bad
  annotations with no failure mode.
  """
  def failure_mode_counts(scope, reviewer) do
    modes =
      Repo.all(
        from [a] in scoped_annotations(scope, reviewer),
          where: a.verdict == :bad,
          join: am in "annotation_failure_modes",
          on: am.annotation_id == a.id,
          join: m in FailureMode,
          on: m.id == am.failure_mode_id and is_nil(m.merged_into_id),
          group_by: m.id,
          order_by: [desc: count(a.id), asc: m.name],
          select: %{mode: m, count: count(a.id)}
      )

    no_mode =
      Repo.aggregate(
        from([a] in scoped_annotations(scope, reviewer),
          where:
            a.verdict == :bad and
              not exists(
                from am in "annotation_failure_modes",
                  where: am.annotation_id == parent_as(:annotation).id,
                  select: 1
              )
        ),
        :count
      )

    %{modes: modes, no_mode: no_mode}
  end

  @doc "`[{annotation_id, note}]` for the reviewer's bad annotations in scope with a note."
  def bad_notes(scope, reviewer) do
    Repo.all(
      from [a] in scoped_annotations(scope, reviewer),
        where: a.verdict == :bad and fragment("btrim(coalesce(?, '')) <> ''", a.note),
        order_by: a.id,
        select: {a.id, a.note}
    )
  end

  defp scoped_annotations(scope, reviewer) do
    query = from a in Annotation, as: :annotation, where: a.reviewer == ^(reviewer || "")

    case scope do
      :all ->
        query

      queue_id ->
        where(
          query,
          [a],
          exists(
            from i in QueueItem,
              where: i.queue_id == ^queue_id and i.trace_id == parent_as(:annotation).trace_id
          )
        )
    end
  end
end
