defmodule TraceViewer.Importers.EvalRunsTest do
  use TraceViewer.DataCase, async: true

  import TraceViewer.Fixtures
  alias TraceViewer.Importers.EvalRuns
  alias TraceViewer.Traces

  @root "test/fixtures/eval_runs"

  defp source, do: source_fixture(%{kind: :eval_runs, name: "Eval runs", root_path: @root})

  defp import!(file, source \\ source()) do
    item = Enum.find(EvalRuns.discover(root: @root), &(Path.basename(&1.path) == file))
    {:ok, trace} = EvalRuns.import(source, item)
    trace
  end

  describe "discover/1" do
    test "finds every json file under the root, in subfolders too" do
      files = EvalRuns.discover(root: @root) |> Enum.map(&Path.basename(&1.path))

      assert files ==
               ~w(with-skill-1.json with-skill-2.json without-1.json without-2.json not-a-run.json)
    end

    test "a missing root finds nothing" do
      assert EvalRuns.discover(root: "test/fixtures/does-not-exist") == []
    end
  end

  describe "import/2" do
    test "maps a run to a trace" do
      trace = import!("with-skill-1.json")

      assert trace.external_id == "counter-with-skill-1"
      assert trace.title == "Add a counter LiveView"
      assert trace.project == "Add a counter LiveView"
      assert trace.model == "claude-sonnet-5-5"
      assert trace.outcome == "checks_pass"
      assert trace.flags == []
      assert Decimal.equal?(trace.cost_usd, Decimal.new("0.12"))
      assert trace.started_at == ~U[2026-11-28 10:00:00Z]
      assert trace.updated_at == ~U[2026-11-28 10:01:01Z]
      assert trace.duration_ms == 61_000

      assert trace.metadata["condition"] == "with skill"
      assert trace.metadata["repeat"] == 1
      assert trace.metadata["checks"] == %{"mix_test" => "pass"}
      assert trace.metadata["turns"] == 2
    end

    test "turns messages into events" do
      trace = import!("with-skill-1.json")
      events = Traces.list_events(trace)

      assert Enum.map(events, & &1.kind) == [
               :user,
               :assistant,
               :tool_call,
               :tool_result,
               :assistant
             ]

      assert trace.event_count == 5

      call = Enum.find(events, &(&1.kind == :tool_call))
      assert call.name == "bash"
      assert call.call_id == "toolu_1"
      assert call.content =~ "mix test"

      result = Enum.find(events, &(&1.kind == :tool_result))
      assert result.call_id == "toolu_1"
      assert result.content == "3 tests, 0 failures"
      refute result.is_error
    end

    test "a failing check, a tool error and a blocked command" do
      trace = import!("with-skill-2.json")

      assert trace.outcome == "checks_fail"
      assert Enum.sort(trace.flags) == [:blocked, :tool_error]
      assert trace.metadata["blocked_commands"] == ["rm -rf deps"]
      assert Enum.any?(Traces.list_events(trace), &(&1.kind == :tool_result and &1.is_error))
    end

    test "truncations and the step limit; tool_result content as blocks" do
      trace = import!("without-1.json")

      assert trace.outcome == "checks_fail"
      assert Enum.sort(trace.flags) == [:hit_step_limit, :truncated]

      result = trace |> Traces.list_events() |> Enum.find(&(&1.kind == :tool_result))
      assert result.content == "1 test, 1 failure"
    end

    test "no checks and no timings" do
      trace = import!("without-2.json")

      assert trace.outcome == "unknown"
      assert trace.started_at == nil
      assert trace.duration_ms == nil
    end

    test "a file that isn't a run is skipped" do
      item =
        Enum.find(EvalRuns.discover(root: @root), &(Path.basename(&1.path) == "not-a-run.json"))

      assert EvalRuns.import(source(), item) == {:skip, :not_a_run}
    end

    test "re-importing updates in place" do
      source = source()
      first = import!("with-skill-1.json", source)
      second = import!("with-skill-1.json", source)
      assert first.id == second.id
    end
  end

  describe "metadata_card/1" do
    test "shows condition, repeat, model and checks" do
      card = "with-skill-2.json" |> import!() |> EvalRuns.metadata_card() |> Map.new()

      assert card["Task"] == "Add a counter LiveView"
      assert card["Condition"] == "with skill"
      assert card["Repeat"] == "2"
      assert card["Model"] == "claude-sonnet-5-5"
      assert card["Checks"] == "credo: fail, mix_test: pass"
      assert card["Blocked commands"] == "rm -rf deps"
      assert card["Tool errors"] == "1"
      assert card["Cost"] == "—"
    end
  end
end
