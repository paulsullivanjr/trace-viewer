defmodule Mix.Tasks.Traces.Import do
  @shortdoc "Imports traces into the app's database (reads the trace folder only)"

  @moduledoc """
  Imports traces from a folder. The folder is only read, never written.

      mix traces.import --source claude_code --root path/to/projects --project flag-service
      mix traces.import --source eval_runs

  Options:

    * `--source` - kind of trace: `claude_code` (default) or `eval_runs`. It must be
      enabled in config (`config :trace_viewer, :sources`).
    * `--root` - folder to read (default: the source's configured root)
    * `--project` - only project folders whose name contains this (Claude Code only)

  Re-running updates traces in place and never touches annotations or queues.
  """
  use Mix.Task

  alias TraceViewer.{Imports, Traces}

  @sources %{"claude_code" => :claude_code, "eval_runs" => :eval_runs}

  @impl Mix.Task
  def run(args) do
    {opts, _rest, invalid} =
      OptionParser.parse(args, strict: [source: :string, root: :string, project: :string])

    if invalid != [], do: Mix.raise("Unknown options: #{inspect(invalid)}")

    source_name = opts[:source] || "claude_code"

    kind =
      Map.get(@sources, source_name) ||
        Mix.raise("Unknown source #{inspect(source_name)}. Supported: claude_code, eval_runs")

    Mix.Task.run("app.start")

    if !Traces.enabled?(kind),
      do: Mix.raise("Source #{source_name} is not enabled in config (:trace_viewer, :sources)")

    root =
      Path.expand(
        opts[:root] || Traces.configured_root(kind) ||
          Mix.raise("No root folder: pass --root or set one for #{source_name} in config")
      )

    {:ok, source} =
      Traces.get_or_create_source(%{
        kind: kind,
        name: Imports.source_name(kind),
        root_path: root
      })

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
