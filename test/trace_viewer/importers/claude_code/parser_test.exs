defmodule TraceViewer.Importers.ClaudeCode.ParserTest do
  use ExUnit.Case, async: true

  alias TraceViewer.Importers.ClaudeCode.Parser

  @root "test/fixtures/claude_code/projects"
  @shop "#{@root}/-Users-me-projects-shop"
  @flags "#{@root}/-Users-me-projects-flag-service"

  defp events(path), do: path |> File.read!() |> Parser.decode()

  defp parse(main, subs \\ []), do: Parser.parse(events(main), Enum.map(subs, &events/1))

  defp kinds(events), do: Enum.map(events, & &1.kind)
  defp top(events), do: Enum.filter(events, &is_nil(&1.parent_seq))
  defp children(events, parent), do: Enum.filter(events, &(&1.parent_seq == parent.seq))

  describe "decode/1" do
    test "skips lines that are not JSON objects" do
      assert [%{"a" => 1}, %{"b" => 2}] = Parser.decode(~s({"a":1}\nnot json\n[1]\n\n{"b":2}\n))
    end
  end

  describe "plain session" do
    setup do: %{parsed: parse("#{@shop}/plain-0001.jsonl")}

    test "trace fields", %{parsed: %{trace: t}} do
      assert t.title == "Add a counter to the home page"
      assert t.project == "shop"
      assert t.model == "claude-opus-5-5"
      assert t.started_at == ~U[2026-11-28 14:00:07Z]
      assert t.updated_at == ~U[2026-11-28 14:01:10Z]
      assert t.duration_ms == 63_000
      assert t.outcome == "unknown"
      assert t.flags == []
    end

    test "tokens include cache tokens and count each message id once", %{parsed: %{trace: t}} do
      assert t.input_tokens == 1150 + 1300 + 1210
      assert t.output_tokens == 20 + 30 + 5
    end

    test "cost is the last recorded totalCostUSD", %{parsed: %{trace: t}} do
      assert Decimal.equal?(t.cost_usd, Decimal.from_float(0.42))
    end

    test "metadata", %{parsed: %{trace: t}} do
      assert t.metadata == %{
               "cwd" => "/Users/me/projects/shop",
               "git_branch" => "main",
               "your_messages" => 1,
               "system_messages" => 0,
               "corrections" => 0,
               "tool_calls" => 2,
               "tool_errors" => 0,
               "subagent_tool_errors" => 0,
               "files_edited" => ["lib/shop_web/live/home_live.ex"],
               "subagents" => [],
               "unmatched_subagents" => 0
             }
    end

    test "events in order, thinking skipped, seq from 0", %{parsed: %{events: events}} do
      assert kinds(events) ==
               [:user, :assistant, :tool_call, :tool_result, :tool_call, :tool_result, :assistant]

      assert Enum.map(events, & &1.seq) == Enum.to_list(0..6)
      assert Enum.all?(events, &is_nil(&1.parent_seq))
    end

    test "tool calls and results", %{parsed: %{events: events}} do
      [_, _, call, result, _, list_result, _] = events
      assert call.name == "Edit"
      assert call.call_id == "toolu_p1"
      assert call.content =~ ~s("file_path": "lib/shop_web/live/home_live.ex")
      assert result.name == "Edit"
      assert result.call_id == "toolu_p1"
      assert result.content == "The file has been updated."
      assert list_result.content == "3 tests, 0 failures"
      assert call.timestamp == ~U[2026-11-28 14:00:28Z]
    end
  end

  describe "injected system messages" do
    setup do: %{parsed: parse("#{@shop}/injected-0002.jsonl")}

    test "are system events, not yours", %{parsed: %{trace: t, events: events}} do
      assert Enum.count(events, &(&1.kind == :system)) == 8
      assert Enum.count(events, &(&1.kind == :user)) == 2
      assert t.title == "Rename module Sandbox to Toolbox"
      assert t.metadata["system_messages"] == 8
      assert t.metadata["your_messages"] == 2
    end

    test "are never flagged as corrections", %{parsed: %{trace: t, events: events}} do
      refute Enum.any?(events, & &1.is_correction)
      assert t.flags == []
    end
  end

  describe "corrections" do
    setup do: %{parsed: parse("#{@shop}/correction-0003.jsonl")}

    test "flags later messages with correction words, never the first", %{parsed: parsed} do
      flagged = for e <- parsed.events, e.is_correction, do: e.content

      assert flagged == ["that's wrong, the tests still fail", "please don't touch the router"]
      assert parsed.trace.metadata["corrections"] == 2
      assert parsed.trace.flags == [:correction]
    end
  end

  describe "tool errors" do
    setup do: %{parsed: parse("#{@shop}/tool-errors-0004.jsonl")}

    test "are marked on the results and counted", %{parsed: %{trace: t, events: events}} do
      errors = Enum.filter(events, & &1.is_error)
      assert length(errors) == 2
      assert Enum.all?(errors, &(&1.kind == :tool_result and &1.name == "Bash"))
      assert t.metadata["tool_errors"] == 2
      assert t.metadata["tool_calls"] == 3
      assert t.flags == [:tool_error]
    end
  end

  describe "subagent in <session>/subagents/" do
    setup do
      subs = ["agent-aaa111.jsonl", "agent-ccc333.jsonl"]

      %{
        parsed:
          parse(
            "#{@flags}/nested-0005.jsonl",
            Enum.map(subs, &"#{@flags}/nested-0005/subagents/#{&1}")
          )
      }
    end

    test "the Agent call becomes a subagent event with the work nested under it",
         %{parsed: %{events: events}} do
      [subagent | _] = Enum.filter(events, &(&1.kind == :subagent))
      assert subagent.name == "tests"
      assert subagent.call_id == "toolu_n1"
      assert subagent.content == "Write failing tests for FlagState in test/flag_state_test.exs"

      work = children(events, subagent)

      assert kinds(work) == [
               :user,
               :tool_call,
               :tool_result,
               :tool_call,
               :tool_result,
               :assistant
             ]

      assert Enum.count(work, & &1.is_error) == 1
      refute Enum.any?(work, & &1.is_correction)
    end

    test "nested events come right after their subagent, the report after them",
         %{parsed: %{events: events}} do
      assert Enum.map(events, & &1.seq) == Enum.to_list(0..(length(events) - 1))

      assert kinds(top(events)) ==
               [:user, :subagent, :tool_result, :assistant, :user, :subagent]

      [_, _, report | _] = top(events)
      assert report.call_id == "toolu_n1"
      assert report.name == "Agent"
    end

    test "an unmatched transcript is kept at the end", %{parsed: %{trace: t, events: events}} do
      last = events |> top() |> List.last()
      assert last.kind == :subagent
      assert last.name == "unmatched"
      assert last.content == "Summarise the README"
      assert kinds(children(events, last)) == [:user, :assistant]
      assert t.metadata["unmatched_subagents"] == 1
    end

    test "metadata and flags count main-thread work; flags see subagent errors",
         %{parsed: %{trace: t}} do
      assert t.metadata["your_messages"] == 2
      assert t.metadata["tool_calls"] == 1
      assert t.metadata["tool_errors"] == 0
      assert t.metadata["subagent_tool_errors"] == 1
      assert t.metadata["subagents"] == ["tests"]
      assert t.metadata["files_edited"] == ["test/flag_state_test.exs"]
      assert t.flags == [:tool_error]
    end
  end

  describe "subagent as agent-*.jsonl next to the session" do
    test "is matched by its brief" do
      %{events: events, trace: t} =
        parse("#{@flags}/agentfile-0006.jsonl", ["#{@flags}/agent-bbb222.jsonl"])

      [subagent] = Enum.filter(events, &(&1.kind == :subagent))
      assert subagent.name == "reviewer"
      assert kinds(children(events, subagent)) == [:user, :tool_call, :tool_result, :assistant]
      assert t.metadata["subagents"] == ["reviewer"]
    end
  end

  describe "sidechain events in the main file" do
    setup do: %{parsed: parse("#{@flags}/sidechain-0007.jsonl")}

    test "are nested under the Task call, not in the main thread",
         %{parsed: %{events: events}} do
      [subagent] = Enum.filter(events, &(&1.kind == :subagent))
      assert subagent.name == "Explore"
      assert kinds(children(events, subagent)) == [:user, :tool_call, :tool_result, :assistant]

      assert kinds(top(events)) ==
               [:user, :subagent, :tool_result, :tool_call, :tool_result, :assistant, :user]
    end

    test "your messages and corrections only count what you typed", %{parsed: %{trace: t}} do
      assert t.metadata["your_messages"] == 2
      assert t.metadata["corrections"] == 1
      assert t.metadata["tool_calls"] == 2
      assert t.flags == [:correction]
    end
  end
end
