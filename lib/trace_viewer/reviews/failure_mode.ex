defmodule TraceViewer.Reviews.FailureMode do
  @moduledoc "A category of problem. Merged modes keep their row and point at `merged_into`."
  use Ecto.Schema
  import Ecto.Changeset

  schema "failure_modes" do
    field :name, :string
    field :description, :string
    field :color, :string

    belongs_to :merged_into, __MODULE__

    timestamps(type: :utc_datetime)
  end

  def changeset(mode, attrs) do
    mode
    |> cast(attrs, [:name, :description, :color])
    |> validate_required([:name])
    |> unique_constraint(:name)
  end
end
