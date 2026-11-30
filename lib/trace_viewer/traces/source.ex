defmodule TraceViewer.Traces.Source do
  @moduledoc "A kind of trace and where it is imported from (the \"channel\")."
  use Ecto.Schema
  import Ecto.Changeset

  @kinds [:claude_code, :eval_runs, :harness, :review_orchestrator, :parity]

  schema "sources" do
    field :kind, Ecto.Enum, values: @kinds
    field :name, :string
    field :root_path, :string
    field :last_imported_at, :utc_datetime

    has_many :traces, TraceViewer.Traces.Trace

    timestamps(type: :utc_datetime)
  end

  def changeset(source, attrs) do
    source
    |> cast(attrs, [:kind, :name, :root_path, :last_imported_at])
    |> validate_required([:kind, :name, :root_path])
  end
end
