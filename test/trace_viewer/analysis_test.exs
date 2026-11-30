defmodule TraceViewer.AnalysisTest do
  use ExUnit.Case, async: true

  alias TraceViewer.Analysis

  # Hand-worked example. Modes: 1 = slow, 2 = wrong, 3 = extra work.
  #
  #   row  verdict  whose        project  source  model    week        modes
  #   r1   bad      claude_work  a        1       opus     2026-11-23  1, 2
  #   r2   bad      claude_work  a        1       opus     2026-11-23  2
  #   r3   bad      not_claude   b        2       sonnet   2026-11-16  -
  #   r4   good     -            b        1       opus     2026-11-16  1 (good: not counted)
  #   r5   good     -            -        2       -        2026-11-02  -
  #   r6   bad      claude_work  a        2       sonnet   2026-11-02  2, 3
  #   r7   good     -            a        1       opus     -           -
  #
  # 7 rated, 4 bad. Mode 2 is on 3 bad traces (75% of bad), modes 1 and 3 on one each
  # (25%). r3 is bad with no mode. Week 2026-11-09 has no traces.
  @rows [
    %{
      trace_id: 1,
      verdict: :bad,
      whose: :claude_work,
      project: "a",
      source_id: 1,
      model: "opus",
      week: ~D[2026-11-23],
      mode_ids: [1, 2]
    },
    %{
      trace_id: 2,
      verdict: :bad,
      whose: :claude_work,
      project: "a",
      source_id: 1,
      model: "opus",
      week: ~D[2026-11-23],
      mode_ids: [2]
    },
    %{
      trace_id: 3,
      verdict: :bad,
      whose: :not_claude,
      project: "b",
      source_id: 2,
      model: "sonnet",
      week: ~D[2026-11-16],
      mode_ids: []
    },
    %{
      trace_id: 4,
      verdict: :good,
      whose: nil,
      project: "b",
      source_id: 1,
      model: "opus",
      week: ~D[2026-11-16],
      mode_ids: [1]
    },
    %{
      trace_id: 5,
      verdict: :good,
      whose: nil,
      project: nil,
      source_id: 2,
      model: nil,
      week: ~D[2026-11-02],
      mode_ids: []
    },
    %{
      trace_id: 6,
      verdict: :bad,
      whose: :claude_work,
      project: "a",
      source_id: 2,
      model: "sonnet",
      week: ~D[2026-11-02],
      mode_ids: [2, 3]
    },
    %{
      trace_id: 7,
      verdict: :good,
      whose: nil,
      project: "a",
      source_id: 1,
      model: "opus",
      week: nil,
      mode_ids: []
    }
  ]

  describe "summary/1" do
    test "rated, bad, bad rate and its Wilson interval" do
      s = Analysis.summary(@rows)

      assert {s.rated, s.bad} == {7, 4}
      assert_in_delta s.bad_rate, 4 / 7, 0.0001
      {low, high} = s.interval
      assert_in_delta low, 0.2505, 0.0001
      assert_in_delta high, 0.8418, 0.0001
    end

    test "counts per mode on bad traces, with share of bad, most first" do
      s = Analysis.summary(@rows)

      assert [{2, 3, 0.75}, {1, 1, 0.25}, {3, 1, 0.25}] ==
               Enum.map(s.modes, &{&1.mode_id, &1.count, &1.share})

      assert s.no_mode == 1
    end

    test "no rows" do
      assert %{rated: 0, bad: 0, bad_rate: nil, interval: nil, modes: [], no_mode: 0} =
               Analysis.summary([])
    end
  end

  describe "breakdown/2" do
    test "by whose: most bad first, missing value last" do
      assert [
               %{key: :claude_work, rated: 3, bad: 3, modes: %{1 => 1, 2 => 3, 3 => 1}},
               %{key: :not_claude, rated: 1, bad: 1, modes: %{}},
               %{key: nil, rated: 3, bad: 0, modes: %{}}
             ] = Analysis.breakdown(@rows, :whose)
    end

    test "by source: ties on bad go to the one with more rated" do
      assert [{1, 4, 2}, {2, 3, 2}] ==
               Enum.map(Analysis.breakdown(@rows, :source), &{&1.key, &1.rated, &1.bad})
    end

    test "by project and model" do
      assert [{"a", 4, 3}, {"b", 2, 1}, {nil, 1, 0}] ==
               Enum.map(Analysis.breakdown(@rows, :project), &{&1.key, &1.rated, &1.bad})

      assert [{"opus", 4, 2}, {"sonnet", 2, 2}, {nil, 1, 0}] ==
               Enum.map(Analysis.breakdown(@rows, :model), &{&1.key, &1.rated, &1.bad})
    end

    test "by week: newest first, no week last" do
      assert [
               %{key: ~D[2026-11-23], rated: 2, bad: 2, modes: %{1 => 1, 2 => 2}},
               %{key: ~D[2026-11-16], rated: 2, bad: 1, modes: %{}},
               %{key: ~D[2026-11-02], rated: 2, bad: 1, modes: %{2 => 1, 3 => 1}},
               %{key: nil, rated: 1, bad: 0}
             ] = Analysis.breakdown(@rows, :week)
    end
  end

  describe "weekly_trend/3" do
    test "consecutive weeks up to the latest, empty weeks included" do
      trend = Analysis.weekly_trend(@rows, 2, 4)

      assert trend.weeks == [~D[2026-11-02], ~D[2026-11-09], ~D[2026-11-16], ~D[2026-11-23]]
      assert trend.bad == [1, 0, 1, 2]
      assert trend.rated == [2, 0, 2, 2]

      # Top 2 by bad traces in the window; mode 1 beats mode 3 on id when tied.
      assert [%{mode_id: 2, counts: [1, 0, 0, 2]}, %{mode_id: 1, counts: [0, 0, 0, 1]}] =
               trend.modes
    end

    test "only counts the window, and leaves out modes with nothing in it" do
      trend = Analysis.weekly_trend(@rows, 3, 2)

      assert trend.weeks == [~D[2026-11-16], ~D[2026-11-23]]
      assert [{2, [0, 2]}, {1, [0, 1]}] == Enum.map(trend.modes, &{&1.mode_id, &1.counts})
    end

    test "no dated rows" do
      assert %{weeks: [], modes: [], bad: [], rated: []} = Analysis.weekly_trend([], 5, 12)
    end
  end

  describe "week_of/1" do
    test "the Monday of the local week" do
      assert Analysis.week_of(~U[2026-11-25 12:00:00Z]) == ~D[2026-11-23]
      assert Analysis.week_of(nil) == nil
    end
  end
end
