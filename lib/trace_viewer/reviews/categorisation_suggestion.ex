defmodule TraceViewer.Reviews.CategorisationSuggestion do
  @moduledoc "A suggested failure mode. `accepted` is nil until you accept or reject it."
  use Ecto.Schema
  import Ecto.Changeset

  schema "categorisation_suggestions" do
    field :name, :string
    field :definition, :string
    field :annotation_ids, {:array, :integer}, default: []
    field :accepted, :boolean

    belongs_to :categorisation, TraceViewer.Reviews.Categorisation
  end

  def changeset(suggestion, attrs) do
    suggestion
    |> cast(attrs, [:name, :definition, :annotation_ids, :accepted])
    |> validate_required([:name])
  end
end
