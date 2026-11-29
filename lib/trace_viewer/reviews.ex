defmodule TraceViewer.Reviews do
  @moduledoc "Queues, annotations, failure modes and categorisation runs."
  import Ecto.Query

  alias TraceViewer.Repo
  alias TraceViewer.Traces.Trace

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

  def get_queue!(id), do: Repo.get!(Queue, id)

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

  ## Annotations

  def get_annotation(trace_id, reviewer) do
    Annotation
    |> Repo.get_by(trace_id: trace_id, reviewer: reviewer)
    |> Repo.preload(:failure_modes)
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
