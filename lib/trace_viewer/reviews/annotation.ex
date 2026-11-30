defmodule TraceViewer.Reviews.Annotation do
  @moduledoc "One reviewer's verdict on one trace, shared across queues."
  use Ecto.Schema
  import Ecto.Changeset

  @whose [:claude_work, :claude_review_missed, :not_claude, :model, :harness, :task]

  schema "annotations" do
    field :reviewer, :string
    field :verdict, Ecto.Enum, values: [:good, :bad, :skip]
    field :note, :string
    field :ideal_output, :string
    field :whose, Ecto.Enum, values: @whose

    belongs_to :trace, TraceViewer.Traces.Trace
    belongs_to :first_problem_event, TraceViewer.Traces.Event

    many_to_many :failure_modes, TraceViewer.Reviews.FailureMode,
      join_through: "annotation_failure_modes",
      on_replace: :delete

    timestamps(type: :utc_datetime)
  end

  @doc "`trace_id` and `reviewer` are set by the caller, never cast."
  def changeset(annotation, attrs) do
    annotation
    |> cast(attrs, [:verdict, :note, :ideal_output, :whose, :first_problem_event_id])
    |> validate_required([:reviewer])
    |> unique_constraint([:trace_id, :reviewer])
  end
end
