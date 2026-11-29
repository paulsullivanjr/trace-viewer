defmodule TraceViewer.Repo.Migrations.CreateTracesTables do
  use Ecto.Migration

  def change do
    create table(:sources) do
      add :kind, :string, null: false
      add :name, :string, null: false
      add :root_path, :string, null: false
      add :last_imported_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create table(:traces) do
      add :source_id, references(:sources, on_delete: :delete_all), null: false
      add :external_id, :string, null: false
      add :title, :text
      add :project, :string
      # The trace's own start and last-activity times (not import times).
      add :started_at, :utc_datetime
      add :updated_at, :utc_datetime
      add :duration_ms, :integer
      add :model, :string
      add :input_tokens, :integer
      add :output_tokens, :integer
      add :cost_usd, :decimal
      add :outcome, :string
      add :metadata, :map, null: false, default: %{}
      add :flags, {:array, :string}, null: false, default: []
      add :event_count, :integer, null: false, default: 0

      add :inserted_at, :utc_datetime, null: false
      add :imported_at, :utc_datetime, null: false
    end

    create unique_index(:traces, [:source_id, :external_id])
    create index(:traces, [:source_id, :started_at])

    create table(:events) do
      add :trace_id, references(:traces, on_delete: :delete_all), null: false
      add :seq, :integer, null: false
      add :parent_event_id, references(:events, on_delete: :delete_all)
      add :kind, :string, null: false
      add :name, :string
      add :call_id, :string
      add :content, :text
      add :is_error, :boolean, null: false, default: false
      add :tokens, :integer
      add :timestamp, :utc_datetime
    end

    create unique_index(:events, [:trace_id, :seq])
    create index(:events, [:parent_event_id])
  end
end
