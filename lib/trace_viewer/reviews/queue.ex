defmodule TraceViewer.Reviews.Queue do
  @moduledoc "A named set of traces chosen for review together."
  use Ecto.Schema
  import Ecto.Changeset

  schema "queues" do
    field :name, :string
    field :description, :string

    belongs_to :source, TraceViewer.Traces.Source
    has_many :items, TraceViewer.Reviews.QueueItem

    timestamps(type: :utc_datetime)
  end

  def changeset(queue, attrs) do
    queue
    |> cast(attrs, [:name, :description, :source_id])
    |> validate_required([:name])
  end
end
