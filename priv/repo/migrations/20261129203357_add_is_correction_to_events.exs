defmodule TraceViewer.Repo.Migrations.AddIsCorrectionToEvents do
  use Ecto.Migration

  def change do
    alter table(:events) do
      add :is_correction, :boolean, null: false, default: false
    end
  end
end
