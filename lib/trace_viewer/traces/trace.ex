defmodule TraceViewer.Traces.Trace do
  @moduledoc """
  One run: a session, a harness task, a review run.

  `started_at` and `updated_at` are the trace's own times. The import time is
  kept in `inserted_at` / `imported_at`.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @flags [:correction, :tool_error, :blocked, :truncated, :hit_step_limit]

  schema "traces" do
    field :external_id, :string
    field :title, :string
    field :project, :string
    field :started_at, :utc_datetime
    field :updated_at, :utc_datetime
    field :duration_ms, :integer
    field :model, :string
    field :input_tokens, :integer
    field :output_tokens, :integer
    field :cost_usd, :decimal
    field :outcome, :string
    field :metadata, :map, default: %{}
    field :flags, {:array, Ecto.Enum}, values: @flags, default: []
    field :event_count, :integer, default: 0
    # The current reviewer's verdict, filled in by Traces.list_traces/3 for the status mark.
    field :verdict, Ecto.Enum, values: [:good, :bad, :skip], virtual: true

    belongs_to :source, TraceViewer.Traces.Source
    has_many :events, TraceViewer.Traces.Event

    timestamps(type: :utc_datetime, updated_at: :imported_at)
  end

  @fields [
    :external_id,
    :title,
    :project,
    :started_at,
    :updated_at,
    :duration_ms,
    :model,
    :input_tokens,
    :output_tokens,
    :cost_usd,
    :outcome,
    :metadata,
    :flags,
    :event_count
  ]

  @doc "Changeset for imported data. `source_id` is set by the caller, never cast."
  def changeset(trace, attrs) do
    trace
    |> cast(attrs, @fields)
    |> validate_required([:external_id])
    |> unique_constraint([:source_id, :external_id])
  end
end
