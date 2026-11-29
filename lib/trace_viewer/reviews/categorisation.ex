defmodule TraceViewer.Reviews.Categorisation do
  @moduledoc "One run of the categorise step over bad-trace notes (queue nil = all)."
  use Ecto.Schema
  import Ecto.Changeset

  schema "categorisations" do
    field :run_at, :utc_datetime
    field :model, :string
    field :raw_output, :string
    field :status, Ecto.Enum, values: [:running, :done, :failed]

    belongs_to :queue, TraceViewer.Reviews.Queue
    has_many :suggestions, TraceViewer.Reviews.CategorisationSuggestion
  end

  def changeset(categorisation, attrs) do
    categorisation
    |> cast(attrs, [:queue_id, :run_at, :model, :raw_output, :status])
    |> validate_required([:run_at, :status])
  end
end
