defmodule TraceViewer.Imports do
  @moduledoc """
  Runs imports: the same loop for `mix traces.import`, the Import page and the Traces
  page. Trace folders are only read. Re-importing updates traces in place and never
  touches annotations or queues.

  Progress goes out on the `"imports"` PubSub topic:

    * `{:import_progress, source_id, counts}`, after each session, where counts also has
      `:done` and `:total`
    * `{:import_finished, source_id, result}`, once at the end (see `run/2`)
  """
  import Ecto.Query

  alias TraceViewer.{Importer, Repo, Traces}
  alias TraceViewer.Traces.{Source, Trace}

  @topic "imports"
  @pubsub TraceViewer.PubSub
  @supervisor TraceViewer.ImportSupervisor
  @registry TraceViewer.ImportRegistry

  def subscribe, do: Phoenix.PubSub.subscribe(@pubsub, @topic)

  @names %{claude_code: "Claude Code", eval_runs: "Eval runs"}

  @doc "A source kind's display name."
  def source_name(kind), do: Map.get(@names, kind, kind |> to_string() |> String.capitalize())

  @doc """
  Adds a source for each kind enabled in config that has a root folder, unless one
  with that kind and root exists already. No folder is assumed by default.
  """
  def ensure_configured_sources do
    for {kind, _opts} <- Application.get_env(:trace_viewer, :sources, []),
        root = Traces.configured_root(kind) do
      Traces.get_or_create_source(%{
        kind: kind,
        name: source_name(kind),
        root_path: Path.expand(root)
      })
    end

    :ok
  end

  @doc "Whether an import of this source is running right now."
  def running?(source_id), do: Registry.lookup(@registry, source_id) != []

  @doc """
  Starts `run/2` in the background. Returns `{:error, :already_running}` if this
  source is already being imported.
  """
  def start(%Source{} = source, opts \\ []) do
    caller = self()
    ref = make_ref()

    {:ok, _pid} =
      Task.Supervisor.start_child(@supervisor, fn ->
        # The registry entry lives as long as this task, so a crash frees the source too.
        case Registry.register(@registry, source.id, nil) do
          {:ok, _} ->
            send(caller, {ref, :ok})
            run(source, opts)

          {:error, {:already_registered, _}} ->
            send(caller, {ref, {:error, :already_running}})
        end
      end)

    receive do
      {^ref, result} -> result
    end
  end

  @doc """
  Imports every item the source's importer finds under its root folder, and returns
  `%{new:, changed:, unchanged:, skipped:, failed:, failures: [{path, message}]}`.

  "Changed" means the trace existed but its last-event time or event count differs.
  Every trace is saved either way. Options: `:project`, a folder-name filter.
  """
  def run(%Source{} = source, opts \\ []) do
    importer = Importer.for_kind(source.kind) || raise("No importer for #{source.kind} yet")
    items = importer.discover(root: source.root_path, project: opts[:project])
    total = length(items)
    before = existing(source)

    empty = %{new: 0, changed: 0, unchanged: 0, skipped: 0, failed: 0, failures: []}

    result =
      items
      |> Enum.with_index(1)
      |> Enum.reduce(empty, fn {item, done}, acc ->
        acc = count(acc, item, import_one(importer, source, item), before)
        broadcast({:import_progress, source.id, Map.merge(acc, %{done: done, total: total})})
        acc
      end)
      |> Map.update!(:failures, &Enum.reverse/1)

    {:ok, _source} = Traces.mark_imported(source)
    # Free the source before saying so, so whoever hears "finished" can start again.
    # (A no-op outside start/2; a crash frees it too.)
    Registry.unregister(@registry, source.id)
    broadcast({:import_finished, source.id, result})
    result
  end

  # external_id => {updated_at, event_count} for the source's traces before this import.
  defp existing(source) do
    from(t in Trace,
      where: t.source_id == ^source.id,
      select: {t.external_id, {t.updated_at, t.event_count}}
    )
    |> Repo.all()
    |> Map.new()
  end

  defp fingerprint(trace), do: {trace.updated_at, trace.event_count}

  defp count(acc, _item, {:ok, trace}, before) do
    case Map.fetch(before, trace.external_id) do
      :error -> bump(acc, :new)
      {:ok, seen} -> bump(acc, if(seen == fingerprint(trace), do: :unchanged, else: :changed))
    end
  end

  defp count(acc, _item, {:skip, _reason}, _before), do: bump(acc, :skipped)

  defp count(acc, item, {:error, message}, _before) do
    acc |> bump(:failed) |> Map.update!(:failures, &[{item.path, message} | &1])
  end

  defp bump(acc, key), do: Map.update!(acc, key, &(&1 + 1))

  # One bad session (unreadable file, unexpected data) shouldn't stop the whole import.
  defp import_one(importer, source, item) do
    case importer.import(source, item) do
      {:error, %Ecto.Changeset{} = changeset} -> {:error, inspect(changeset.errors)}
      result -> result
    end
  rescue
    e -> {:error, Exception.message(e)}
  end

  defp broadcast(message), do: Phoenix.PubSub.broadcast(@pubsub, @topic, message)
end
