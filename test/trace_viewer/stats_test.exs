defmodule TraceViewer.StatsTest do
  use ExUnit.Case, async: true

  alias TraceViewer.Stats

  # Reference values computed with the textbook formula in Python (z = 1.96).
  test "wilson/2 gives the 95% interval" do
    assert_interval(Stats.wilson(7, 10), {0.3968, 0.8922})
    assert_interval(Stats.wilson(166, 233), {0.6513, 0.7667})
  end

  test "wilson/2 for bad rates (hand-worked: 4 of 7, 38 of 120, 1 of 10)" do
    assert_interval(Stats.wilson(4, 7), {0.2505, 0.8418})
    assert_interval(Stats.wilson(38, 120), {0.2402, 0.4045})
    assert_interval(Stats.wilson(1, 10), {0.0179, 0.4042})
  end

  test "wilson/2 stays inside 0..1 at the edges" do
    assert_interval(Stats.wilson(0, 10), {0.0, 0.2775})
    assert_interval(Stats.wilson(10, 10), {0.7225, 1.0})
  end

  test "wilson/2 is nil with no data" do
    assert Stats.wilson(0, 0) == nil
  end

  defp assert_interval({low, high}, {exp_low, exp_high}) do
    assert_in_delta low, exp_low, 0.0001
    assert_in_delta high, exp_high, 0.0001
  end
end
