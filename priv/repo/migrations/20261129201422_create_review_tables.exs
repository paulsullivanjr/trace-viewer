defmodule TraceViewer.Repo.Migrations.CreateReviewTables do
  use Ecto.Migration

  def change do
    create table(:queues) do
      add :name, :string, null: false
      add :description, :text
      add :source_id, references(:sources, on_delete: :nilify_all)

      timestamps(type: :utc_datetime)
    end

    create index(:queues, [:source_id])

    create table(:queue_items) do
      add :queue_id, references(:queues, on_delete: :delete_all), null: false
      add :trace_id, references(:traces, on_delete: :delete_all), null: false
      add :position, :integer, null: false
    end

    create unique_index(:queue_items, [:queue_id, :trace_id])
    create index(:queue_items, [:trace_id])

    create table(:failure_modes) do
      add :name, :string, null: false
      add :description, :text
      add :color, :string
      add :merged_into_id, references(:failure_modes, on_delete: :nilify_all)

      timestamps(type: :utc_datetime)
    end

    create unique_index(:failure_modes, [:name])
    create index(:failure_modes, [:merged_into_id])

    create table(:annotations) do
      add :trace_id, references(:traces, on_delete: :delete_all), null: false
      add :reviewer, :string, null: false
      add :verdict, :string
      add :note, :text
      add :first_problem_event_id, references(:events, on_delete: :nilify_all)
      add :whose, :string

      timestamps(type: :utc_datetime)
    end

    create unique_index(:annotations, [:trace_id, :reviewer])
    create index(:annotations, [:first_problem_event_id])

    create table(:annotation_failure_modes, primary_key: false) do
      add :annotation_id, references(:annotations, on_delete: :delete_all), null: false
      add :failure_mode_id, references(:failure_modes, on_delete: :delete_all), null: false
    end

    create unique_index(:annotation_failure_modes, [:annotation_id, :failure_mode_id])
    create index(:annotation_failure_modes, [:failure_mode_id])

    create table(:categorisations) do
      add :queue_id, references(:queues, on_delete: :delete_all)
      add :run_at, :utc_datetime, null: false
      add :model, :string
      add :raw_output, :text
      add :status, :string, null: false
    end

    create index(:categorisations, [:queue_id])

    create table(:categorisation_suggestions) do
      add :categorisation_id, references(:categorisations, on_delete: :delete_all), null: false
      add :name, :string, null: false
      add :definition, :text
      add :annotation_ids, {:array, :integer}, null: false, default: []
      add :accepted, :boolean
    end

    create index(:categorisation_suggestions, [:categorisation_id])
  end
end
