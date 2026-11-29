defmodule TraceViewer.Traces do
  @moduledoc "Sources, traces and their events: what importers write."
  import Ecto.Query

  alias TraceViewer.Repo
  alias TraceViewer.Traces.{Event, Source, Trace}

  ## Sources

  def list_sources, do: Repo.all(from s in Source, order_by: s.name)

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

  ## Events

  def list_events(%Trace{id: trace_id}) do
    Repo.all(from e in Event, where: e.trace_id == ^trace_id, order_by: e.seq)
  end

  @doc """
  Replaces all of a trace's events in one transaction and updates `event_count`.

  An event may give `parent_seq` (the `seq` of an earlier event) to nest under it.
  Returns `{:ok, count}`, or `{:error, changeset}` with nothing changed.
  """
  def replace_events(%Trace{} = trace, events_attrs) do
    Repo.transact(fn ->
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
        {:ok, count}
      end
    end)
  end
end
