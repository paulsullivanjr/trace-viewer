defmodule TraceViewer.Repo.Migrations.AddIdealOutputToAnnotations do
  use Ecto.Migration

  def change do
    alter table(:annotations) do
      add :ideal_output, :text
    end
  end
end
