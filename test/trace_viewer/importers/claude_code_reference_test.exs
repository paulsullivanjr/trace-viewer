defmodule TraceViewer.Importers.ClaudeCodeReferenceTest do
  @moduledoc """
  Our counts must match review_sessions.py and review_delegations.py on the same fixtures.
  The expected numbers come from `python3 -I test/fixtures/claude_code/reference_counts.py`.
  """
  use ExUnit.Case, async: true

  alias TraceViewer.Importers.ClaudeCode

  # review_sessions.py, per main session file.
  @sessions %{
    "plain-0001" => %{you: 1, corr: 0, system: 0, tools: 2, errors: 0},
    "injected-0002" => %{you: 2, corr: 0, system: 8, tools: 1, errors: 0},
    "correction-0003" => %{you: 4, corr: 2, system: 0, tools: 1, errors: 0},
    "tool-errors-0004" => %{you: 1, corr: 0, system: 0, tools: 3, errors: 2},
    "nested-0005" => %{you: 2, corr: 0, system: 0, tools: 1, errors: 0},
    "agentfile-0006" => %{you: 1, corr: 0, system: 0, tools: 1, errors: 0},
    # Includes the sidechain subagent's brief and tool call, which review_sessions.py
    # counts as yours (it reads every event in the file). See the sidechain test below.
    "sidechain-0007" => %{you: 3, corr: 1, system: 0, tools: 3, errors: 0}
  }

  # review_delegations.py: subagent type => tool calls and errors in its transcript.
  @delegations %{
    "agentfile-0006" => %{"reviewer" => {1, 0}},
    "nested-0005" => %{"tests" => {2, 1}},
    "sidechain-0007" => %{"Explore" => {1, 0}}
  }

  setup_all do
    parsed =
      for item <- ClaudeCode.discover(root: "test/fixtures/claude_code/projects"), into: %{} do
        {item.external_id, ClaudeCode.parse_item(item)}
      end

    %{parsed: parsed}
  end

  defp nested(events), do: Enum.reject(events, &is_nil(&1.parent_seq))

  test "session counts match review_sessions.py (all events in the main file)", %{parsed: parsed} do
    for {id, expected} <- @sessions do
      %{events: events} = parsed[id]
      # review_sessions.py reads only the main file: top level plus its own sidechain events.
      in_main_file =
        if id == "sidechain-0007", do: events, else: Enum.filter(events, &is_nil(&1.parent_seq))

      actual = %{
        you: Enum.count(in_main_file, &(&1.kind == :user)),
        corr: Enum.count(in_main_file, & &1.is_correction),
        system: Enum.count(in_main_file, &(&1.kind == :system)),
        # An "unmatched" subagent has no call id: it's a found transcript, not a call.
        tools: Enum.count(in_main_file, &(&1.kind in [:tool_call, :subagent] and &1.call_id)),
        errors: Enum.count(in_main_file, &(&1.kind == :tool_result and &1.is_error))
      }

      assert actual == expected, "#{id}: got #{inspect(actual)}"
    end
  end

  test "trace metadata matches review_sessions.py where no sidechains are involved",
       %{parsed: parsed} do
    for {id, e} <- @sessions, id != "sidechain-0007" do
      m = parsed[id].trace.metadata

      assert {m["your_messages"], m["corrections"], m["system_messages"], m["tool_calls"],
              m["tool_errors"]} == {e.you, e.corr, e.system, e.tools, e.errors},
             id
    end
  end

  test "sidechain session: main thread plus subagent adds up to review_sessions.py",
       %{parsed: parsed} do
    %{trace: %{metadata: m}, events: events} = parsed["sidechain-0007"]
    e = @sessions["sidechain-0007"]
    sub = nested(events)

    assert m["your_messages"] + Enum.count(sub, &(&1.kind == :user)) == e.you
    assert m["tool_calls"] + Enum.count(sub, &(&1.kind == :tool_call)) == e.tools
    assert m["corrections"] == e.corr
  end

  test "subagent work matches review_delegations.py", %{parsed: parsed} do
    for {id, by_type} <- @delegations, {type, {tools, errors}} <- by_type do
      events = parsed[id].events
      subagent = Enum.find(events, &(&1.kind == :subagent and &1.name == type))
      work = Enum.filter(events, &(&1.parent_seq == subagent.seq))

      assert Enum.count(work, &(&1.kind == :tool_call)) == tools, "#{id}/#{type} tool calls"

      assert Enum.count(work, &(&1.kind == :tool_result and &1.is_error)) == errors,
             "#{id}/#{type} errors"
    end
  end

  test "one subagent transcript is unmatched, as review_delegations.py reports",
       %{parsed: parsed} do
    total =
      parsed |> Map.values() |> Enum.map(& &1.trace.metadata["unmatched_subagents"]) |> Enum.sum()

    assert total == 1
  end
end
