defmodule TraceViewer.Importers.ClaudeCode do
  @moduledoc """
  Imports Claude Code sessions from `~/.claude/projects` (or a copy of it). Read-only.

  Layout: `<root>/<project folder>/<session id>.jsonl` is a session. Its subagent
  transcripts are any `.jsonl` under `<project folder>/<session id>/` (e.g.
  `subagents/agent-*.jsonl`), or `agent-*.jsonl` files next to it whose `sessionId`
  matches. Sidechain events inside the session file are handled by the parser.
  """
  @behaviour TraceViewer.Importer

  alias TraceViewer.Importers.ClaudeCode.Parser
  alias TraceViewer.Traces

  @impl true
  def discover(opts) do
    root = opts |> Keyword.fetch!(:root) |> Path.expand()
    project = Keyword.get(opts, :project) || ""

    case File.ls(root) do
      {:ok, names} ->
        names
        |> Enum.sort()
        |> Enum.filter(&String.contains?(&1, project))
        |> Enum.map(&Path.join(root, &1))
        |> Enum.filter(&File.dir?/1)
        |> Enum.flat_map(&discover_project/1)

      {:error, _} ->
        []
    end
  end

  defp discover_project(dir) do
    {agent_files, sessions} =
      dir
      |> Path.join("*.jsonl")
      |> Path.wildcard()
      |> Enum.sort()
      |> Enum.split_with(&String.starts_with?(Path.basename(&1), "agent-"))

    agents_by_session = Enum.group_by(agent_files, &session_id/1)

    for path <- sessions do
      id = Path.basename(path, ".jsonl")
      nested = dir |> Path.join(id) |> Path.join("**/*.jsonl") |> Path.wildcard() |> Enum.sort()

      %{
        external_id: id,
        path: path,
        project_folder: Path.basename(dir),
        subagent_paths: nested ++ Map.get(agents_by_session, id, [])
      }
    end
  end

  defp session_id(path) do
    path
    |> File.stream!()
    |> Enum.find_value(fn line ->
      case Jason.decode(line) do
        {:ok, %{"sessionId" => id}} -> id
        _ -> nil
      end
    end)
  end

  @doc "Reads and parses an item without touching the database."
  def parse_item(item) do
    Parser.parse(read(item.path), Enum.map(item.subagent_paths, &read/1))
  end

  defp read(path), do: path |> File.read!() |> Parser.decode()

  @impl true
  def import(source, item) do
    case parse_item(item) do
      %{events: []} ->
        {:skip, :no_messages}

      %{trace: attrs, events: events} ->
        attrs =
          attrs
          |> Map.put(:external_id, item.external_id)
          |> Map.update!(:project, &(&1 || item.project_folder))

        Traces.save_trace(source, attrs, events)
    end
  end

  @impl true
  def metadata_card(trace) do
    m = trace.metadata

    [
      {"Project", trace.project},
      {"Git branch", m["git_branch"]},
      {"Model", trace.model},
      {"Duration", duration(trace.duration_ms)},
      {"Tokens", "#{trace.input_tokens || 0} in / #{trace.output_tokens || 0} out"},
      {"Cost", trace.cost_usd && "$#{Decimal.round(trace.cost_usd, 2)}"},
      {"Corrections", to_string(m["corrections"] || 0)},
      {"Tool errors", tool_errors(m["tool_errors"] || 0, m["subagent_tool_errors"] || 0)},
      {"Files edited", list(m["files_edited"])},
      {"Subagents used", list(m["subagents"])}
    ]
    |> Enum.map(fn {label, value} -> {label, value || "—"} end)
  end

  # The main-session count matches review_sessions.py; subagent errors are shown beside it.
  defp tool_errors(main, 0), do: to_string(main)
  defp tool_errors(main, sub), do: "#{main} · #{sub} in subagents"

  defp duration(nil), do: nil
  defp duration(ms) when ms < 60_000, do: "#{div(ms, 1000)}s"
  defp duration(ms), do: "#{div(ms, 60_000)}m #{rem(div(ms, 1000), 60)}s"

  defp list([_ | _] = items), do: Enum.join(items, ", ")
  defp list(_), do: "none"
end
