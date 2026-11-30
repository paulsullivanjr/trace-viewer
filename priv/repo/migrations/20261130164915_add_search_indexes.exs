defmodule TraceViewer.Repo.Migrations.AddSearchIndexes do
  use Ecto.Migration

  # Full-text search for the Traces page. Queries must use these exact expressions
  # (see TraceViewer.Traces) for Postgres to use the indexes. Event content is cut to
  # 100,000 characters: a tsvector over 1 MB would make the insert fail.
  def up do
    execute "CREATE INDEX traces_title_fts ON traces USING gin (to_tsvector('english', coalesce(title, '')))"

    execute "CREATE INDEX annotations_note_fts ON annotations USING gin (to_tsvector('english', coalesce(note, '')))"

    execute "CREATE INDEX events_content_fts ON events USING gin (to_tsvector('english', left(coalesce(content, ''), 100000)))"
  end

  def down do
    execute "DROP INDEX traces_title_fts"
    execute "DROP INDEX annotations_note_fts"
    execute "DROP INDEX events_content_fts"
  end
end
