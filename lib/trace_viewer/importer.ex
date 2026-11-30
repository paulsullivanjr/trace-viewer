defmodule TraceViewer.Importer do
  @moduledoc """
  A source of traces. Each kind of trace (Claude Code sessions, harness runs, ...) has
  one importer that turns its files into the common data model.

  Importers only read their input; they never write to it.
  """

  alias TraceViewer.Traces.{Source, Trace}

  @typedoc "Something found by `discover/1` that `import/2` can turn into one trace."
  @type item :: %{required(:external_id) => String.t(), optional(atom()) => term()}

  @doc "Finds importable items. Options include `:root` and an optional `:project` filter."
  @callback discover(opts :: keyword()) :: [item()]

  @doc "Imports one item as a trace, updating it in place if it was imported before."
  @callback import(Source.t(), item()) ::
              {:ok, Trace.t()} | {:skip, atom()} | {:error, Ecto.Changeset.t()}

  @doc "Label/value pairs for the trace's metadata card."
  @callback metadata_card(Trace.t()) :: [{String.t(), String.t()}]

  @importers %{
    claude_code: TraceViewer.Importers.ClaudeCode,
    eval_runs: TraceViewer.Importers.EvalRuns
  }

  @doc "The importer for a source kind, or nil if that kind has none yet."
  def for_kind(kind), do: Map.get(@importers, kind)
end
