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

  alias TraceViewer.{Imports, Traces}

  @sources %{"claude_code" => {:claude_code, "Claude Code"}}

  @impl Mix.Task
  def run(args) do
    {opts, _rest, invalid} =
      OptionParser.parse(args, strict: [source: :string, root: :string, project: :string])

    if invalid != [], do: Mix.raise("Unknown options: #{inspect(invalid)}")

    source_name = opts[:source] || "claude_code"

    {kind, name} =
      Map.get(@sources, source_name) ||
        Mix.raise("Unknown source #{inspect(source_name)}. Supported: claude_code")

    root = Path.expand(opts[:root] || "~/.claude/projects")
    Mix.Task.run("app.start")

    {:ok, source} = Traces.get_or_create_source(%{kind: kind, name: name, root_path: root})
    result = Imports.run(source, project: opts[:project])

    Mix.shell().info(
      "Imported #{result.new + result.changed + result.unchanged} " <>
        "(#{result.new} new, #{result.changed} changed, #{result.unchanged} unchanged), " <>
        "skipped #{result.skipped}, failed #{result.failed} from #{root}"
    )

    for {path, message} <- result.failures do
      Mix.shell().error("  #{path}: #{message}")
    end
  end
end
