defmodule Mix.Tasks.Traces.Import do
  @shortdoc "Imports traces into the app's database (reads the trace folder only)"

  @moduledoc """
  Imports traces from a folder. The folder is only read, never written.

      mix traces.import --source claude_code --root ~/.claude/projects --project flag-service

  Options:

    * `--source` - kind of trace; only `claude_code` for now (default)
    * `--root` - folder to read (default `~/.claude/projects`)
    * `--project` - only project folders whose name contains this

  Re-running updates traces in place and never touches annotations or queues.
  """
  use Mix.Task

  alias TraceViewer.Traces

  @importers %{
    "claude_code" => {TraceViewer.Importers.ClaudeCode, :claude_code, "Claude Code"}
  }

  @impl Mix.Task
  def run(args) do
    {opts, _rest, invalid} =
      OptionParser.parse(args, strict: [source: :string, root: :string, project: :string])

    if invalid != [], do: Mix.raise("Unknown options: #{inspect(invalid)}")

    source_name = opts[:source] || "claude_code"

    {importer, kind, name} =
      Map.get(@importers, source_name) ||
        Mix.raise("Unknown source #{inspect(source_name)}. Supported: claude_code")

    root = Path.expand(opts[:root] || "~/.claude/projects")
    Mix.Task.run("app.start")

    {:ok, source} = Traces.get_or_create_source(%{kind: kind, name: name, root_path: root})

    results =
      for item <- importer.discover(root: root, project: opts[:project]) do
        {item, import_one(importer, source, item)}
      end

    {:ok, _source} = Traces.mark_imported(source)

    count = fn tag -> Enum.count(results, &(elem(elem(&1, 1), 0) == tag)) end

    Mix.shell().info(
      "Imported #{count.(:ok)}, skipped #{count.(:skip)}, failed #{count.(:error)} from #{root}"
    )

    for {item, {:error, reason}} <- results do
      Mix.shell().error("  #{item.path}: #{reason}")
    end
  end

  # One bad session (unreadable file, unexpected data) shouldn't stop the whole import.
  defp import_one(importer, source, item) do
    case importer.import(source, item) do
      {:error, %Ecto.Changeset{} = changeset} -> {:error, inspect(changeset.errors)}
      result -> result
    end
  rescue
    e -> {:error, Exception.message(e)}
  end
end
