defmodule TraceViewer.Importers.EvalRuns do
  @moduledoc """
  Imports eval runs: one JSON file per run, anywhere under the root folder. Read-only.
  The format is documented in `docs/eval_run_format.md`.
  """
  @behaviour TraceViewer.Importer

  alias TraceViewer.Traces

  @impl true
  def discover(opts) do
    opts
    |> Keyword.fetch!(:root)
    |> Path.expand()
    |> Path.join("**/*.json")
    |> Path.wildcard()
    |> Enum.sort()
    |> Enum.map(&%{external_id: Path.basename(&1, ".json"), path: &1})
  end

  @impl true
  def import(source, item) do
    case item.path |> File.read!() |> Jason.decode!() do
      %{"run_id" => run_id, "messages" => messages} = run
      when is_binary(run_id) and is_list(messages) ->
        events = events(messages)
        Traces.save_trace(source, trace_attrs(run, events), events)

      _ ->
        {:skip, :not_a_run}
    end
  end

  defp trace_attrs(run, events) do
    started = started_at(run)
    duration = get_in(run, ["timings", "duration_ms"])
    tool_errors = Enum.count(events, &(&1.kind == :tool_result and &1.is_error))
    blocked = run["blocked_commands"] || []
    truncations = run["truncations"] || 0

    %{
      external_id: run["run_id"],
      title: run["task"],
      project: run["task"],
      model: run["model"],
      cost_usd: run["cost_usd"],
      started_at: started,
      updated_at: started && duration && DateTime.add(started, duration, :millisecond),
      duration_ms: duration,
      outcome: outcome(run["checks"] || %{}),
      flags:
        Enum.filter(
          [
            tool_errors > 0 && :tool_error,
            blocked != [] && :blocked,
            truncations > 0 && :truncated,
            run["hit_step_limit"] == true && :hit_step_limit
          ],
          & &1
        ),
      event_count: length(events),
      metadata: %{
        "condition" => run["condition"],
        "repeat" => run["repeat"],
        "checks" => run["checks"] || %{},
        "turns" => run["turns"],
        "final" => run["final"],
        "tool_errors" => tool_errors,
        "blocked_commands" => blocked,
        "truncations" => truncations
      }
    }
  end

  defp started_at(run) do
    with started when is_binary(started) <- get_in(run, ["timings", "started_at"]),
         {:ok, dt, _offset} <- DateTime.from_iso8601(started) do
      DateTime.truncate(dt, :second)
    else
      _ -> nil
    end
  end

  defp outcome(checks) when checks == %{}, do: "unknown"

  defp outcome(checks) do
    if Enum.all?(checks, fn {_name, result} -> result == "pass" end),
      do: "checks_pass",
      else: "checks_fail"
  end

  ## Events

  defp events(messages) do
    messages
    |> Enum.flat_map(&message_events/1)
    |> Enum.with_index(fn event, i -> Map.put(event, :seq, i) end)
  end

  defp message_events(%{"role" => role, "content" => text}) when is_binary(text),
    do: [%{kind: kind(role), content: text}]

  defp message_events(%{"role" => role, "content" => blocks}) when is_list(blocks),
    do: Enum.flat_map(blocks, &block_event(role, &1))

  defp message_events(_), do: []

  defp block_event(role, %{"type" => "text", "text" => text}),
    do: [%{kind: kind(role), content: text}]

  defp block_event(_role, %{"type" => "tool_use"} = block) do
    [
      %{
        kind: :tool_call,
        name: block["name"],
        call_id: block["id"],
        content: Jason.encode!(block["input"] || %{})
      }
    ]
  end

  defp block_event(_role, %{"type" => "tool_result"} = block) do
    [
      %{
        kind: :tool_result,
        call_id: block["tool_use_id"],
        content: result_text(block["content"]),
        is_error: block["is_error"] == true
      }
    ]
  end

  defp block_event(_role, _block), do: []

  defp kind("assistant"), do: :assistant
  defp kind(_user), do: :user

  defp result_text(text) when is_binary(text), do: text

  defp result_text(blocks) when is_list(blocks),
    do: blocks |> Enum.map(&(&1["text"] || "")) |> Enum.join("\n")

  defp result_text(_), do: nil

  ## Metadata card

  @impl true
  def metadata_card(trace) do
    m = trace.metadata

    [
      {"Task", trace.title},
      {"Condition", m["condition"]},
      {"Repeat", m["repeat"] && to_string(m["repeat"])},
      {"Model", trace.model},
      {"Checks", checks(m["checks"])},
      {"Turns", m["turns"] && to_string(m["turns"])},
      {"Cost", trace.cost_usd && "$#{Decimal.round(trace.cost_usd, 2)}"},
      {"Duration", duration(trace.duration_ms)},
      {"Tool errors", to_string(m["tool_errors"] || 0)},
      {"Blocked commands", list(m["blocked_commands"])},
      {"Truncations", to_string(m["truncations"] || 0)}
    ]
    |> Enum.map(fn {label, value} -> {label, value || "—"} end)
  end

  defp checks(checks) when is_map(checks) and map_size(checks) > 0,
    do:
      checks |> Enum.sort() |> Enum.map_join(", ", fn {name, result} -> "#{name}: #{result}" end)

  defp checks(_), do: "none"

  defp duration(nil), do: nil
  defp duration(ms) when ms < 60_000, do: "#{div(ms, 1000)}s"
  defp duration(ms), do: "#{div(ms, 60_000)}m #{rem(div(ms, 1000), 60)}s"

  defp list([_ | _] = items), do: Enum.join(items, ", ")
  defp list(_), do: "none"
end
