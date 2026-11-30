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
  def whose_options(:harness), do: [:model, :harness, :task]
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
    Repo.all(from m in FailureMode, where: is_nil(m.merged_into_id), order_by: m.name)
  end

  def create_failure_mode(attrs) do
    %FailureMode{} |> FailureMode.changeset(attrs) |> Repo.insert()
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
end
