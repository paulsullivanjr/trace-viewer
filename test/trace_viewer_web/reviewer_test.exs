defmodule TraceViewerWeb.ReviewerTest do
  use ExUnit.Case, async: true

  alias TraceViewerWeb.Reviewer

  describe "pick_default/2" do
    test "git's user.name, trimmed" do
      assert Reviewer.pick_default({"  Ana Lima\n", 0}, "ana") == "Ana Lima"
    end

    test "falls back to the login name when git has none" do
      assert Reviewer.pick_default({"", 1}, "ana") == "ana"
      assert Reviewer.pick_default({"\n", 0}, "ana") == "ana"
    end

    test "nil when there's neither, or the name is unusable" do
      assert Reviewer.pick_default({"", 1}, nil) == nil
      assert Reviewer.pick_default({"", 1}, "") == nil
      assert Reviewer.pick_default({String.duplicate("a", 41), 0}, nil) == nil
    end
  end
end
