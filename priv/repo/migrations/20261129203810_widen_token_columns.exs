defmodule TraceViewer.Repo.Migrations.WidenTokenColumns do
  use Ecto.Migration

  # Token totals include cache reads, which reach billions on long sessions.
  def change do
    alter table(:traces) do
      modify :input_tokens, :bigint, from: :integer
      modify :output_tokens, :bigint, from: :integer
      modify :duration_ms, :bigint, from: :integer
    end

    alter table(:events) do
      modify :tokens, :bigint, from: :integer
    end
  end
end
