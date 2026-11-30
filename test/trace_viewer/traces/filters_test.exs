defmodule TraceViewer.Traces.FiltersTest do
  use ExUnit.Case, async: true

  alias TraceViewer.Traces.Filters

  test "defaults when params are empty" do
    assert Filters.parse(%{}) == %Filters{source: nil, sort: :newest, flags: []}
  end

  test "parses every filter" do
    params = %{
      "source" => "3",
      "status" => "bad",
      "project" => "shop",
      "dates" => "custom",
      "from" => "2026-11-01",
      "to" => "2026-11-28",
      "flags" => "correction,tool_error",
      "sort" => "costliest",
      "q" => "  migration  "
    }

    assert Filters.parse(params) == %Filters{
             source: 3,
             status: :bad,
             project: "shop",
             dates: :custom,
             from: ~D[2026-11-01],
             to: ~D[2026-11-28],
             flags: [:correction, :tool_error],
             sort: :costliest,
             q: "migration"
           }
  end

  test "drops values it doesn't know instead of failing" do
    params = %{
      "source" => "abc",
      "status" => "maybe",
      "dates" => "1y",
      "from" => "not a date",
      "flags" => "correction,bogus",
      "sort" => "random",
      "q" => "   ",
      "project" => ""
    }

    assert Filters.parse(params) == %Filters{flags: [:correction], sort: :newest}
  end

  test "custom dates keep only valid from/to; other date choices ignore them" do
    assert %{dates: :custom, from: nil, to: ~D[2026-11-28]} =
             Filters.parse(%{"dates" => "custom", "from" => "x", "to" => "2026-11-28"})

    assert %{dates: :d7, from: nil, to: nil} =
             Filters.parse(%{"dates" => "7d", "from" => "2026-11-01"})
  end

  test "to_params/1 round trips and leaves out defaults" do
    params = %{
      "source" => "3",
      "status" => "good",
      "project" => "shop",
      "dates" => "custom",
      "from" => "2026-11-01",
      "to" => "2026-11-28",
      "flags" => "correction,truncated",
      "sort" => "oldest",
      "q" => "fix"
    }

    assert params |> Filters.parse() |> Filters.to_params() == params
    assert Filters.to_params(%Filters{source: 1}) == %{"source" => "1"}
  end

  test "failure mode (an id or none) and queue, for click-through from the Queues page" do
    assert %{mode: 4, queue: 2} = Filters.parse(%{"mode" => "4", "queue" => "2"})
    assert %{mode: :none, queue: nil} = Filters.parse(%{"mode" => "none", "queue" => "x"})
    assert %{mode: nil} = Filters.parse(%{"mode" => "bogus"})

    for params <- [%{"source" => "1", "mode" => "4", "queue" => "2"}, %{"mode" => "none"}] do
      assert params |> Filters.parse() |> Filters.to_params() == params
    end
  end

  test "whose and model, for click-through from the Failure modes page" do
    assert %{whose: :claude_work, model: "opus"} =
             Filters.parse(%{"whose" => "claude_work", "model" => " opus "})

    assert %{whose: nil, model: nil} = Filters.parse(%{"whose" => "bogus", "model" => ""})

    params = %{"source" => "1", "whose" => "not_claude", "model" => "opus"}
    assert params |> Filters.parse() |> Filters.to_params() == params
  end

  test "condition, for comparing eval runs" do
    assert %{condition: "with skill"} = Filters.parse(%{"condition" => " with skill "})
    assert %{condition: nil} = Filters.parse(%{"condition" => ""})

    params = %{"source" => "1", "condition" => "without"}
    assert params |> Filters.parse() |> Filters.to_params() == params
  end
end
