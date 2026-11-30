defmodule TraceViewer.ReviewsFailureModesTest do
  use TraceViewer.DataCase, async: true

  import TraceViewer.Fixtures
  alias TraceViewer.Reviews

  setup do
    source = source_fixture()
    [a, b, c] = for _ <- 1..3, do: trace_fixture(source)
    {:ok, slow} = Reviews.create_failure_mode(%{name: "slow"})
    {:ok, wrong} = Reviews.create_failure_mode(%{name: "wrong"})

    {:ok, ann_a} = Reviews.save_annotation(a, "ana", %{verdict: :bad})
    {:ok, ann_b} = Reviews.save_annotation(b, "ana", %{verdict: :bad})
    {:ok, ann_c} = Reviews.save_annotation(c, "ben", %{verdict: :bad})
    {:ok, _} = Reviews.set_failure_modes(ann_a, [slow.id, wrong.id])
    {:ok, _} = Reviews.set_failure_modes(ann_b, [slow.id])
    {:ok, _} = Reviews.set_failure_modes(ann_c, [slow.id])

    %{slow: slow, wrong: wrong, traces: [a, b, c]}
  end

  defp mode_names(trace, reviewer) do
    trace.id
    |> Reviews.get_annotation(reviewer)
    |> Map.fetch!(:failure_modes)
    |> Enum.map(& &1.name)
    |> Enum.sort()
  end

  describe "update_failure_mode/2" do
    test "renames and describes", %{slow: slow} do
      assert {:ok, mode} =
               Reviews.update_failure_mode(slow, %{name: "too slow", description: "Took ages"})

      assert {mode.name, mode.description} == {"too slow", "Took ages"}
    end

    test "names stay unique and required", %{slow: slow} do
      assert {:error, _} = Reviews.update_failure_mode(slow, %{name: "wrong"})
      assert {:error, _} = Reviews.update_failure_mode(slow, %{name: ""})
    end
  end

  describe "merge_failure_modes/2" do
    test "tags the target everywhere and keeps the old mode as history", %{
      slow: slow,
      wrong: wrong,
      traces: [a, b, c]
    } do
      assert {:ok, _} = Reviews.merge_failure_modes(slow, wrong)

      # Old tag rows stay; lists hide the merged mode.
      assert mode_names(a, "ana") == ["slow", "wrong"]
      assert mode_names(b, "ana") == ["slow", "wrong"]
      assert mode_names(c, "ben") == ["slow", "wrong"]
      assert Reviews.get_failure_mode(slow.id).merged_into_id == wrong.id
      assert Enum.map(Reviews.list_failure_modes(), & &1.name) == ["wrong"]
      assert Enum.map(Reviews.merged_from(wrong), & &1.name) == ["slow"]
    end

    test "modes merged earlier follow along", %{slow: slow, wrong: wrong} do
      {:ok, extra} = Reviews.create_failure_mode(%{name: "extra"})
      {:ok, _} = Reviews.merge_failure_modes(extra, slow)
      {:ok, _} = Reviews.merge_failure_modes(slow, wrong)

      assert Reviews.get_failure_mode(extra.id).merged_into_id == wrong.id
      assert Enum.map(Reviews.merged_from(wrong), & &1.name) == ["extra", "slow"]
    end

    test "not into itself or into a merged mode", %{slow: slow, wrong: wrong} do
      assert {:error, :invalid_merge} = Reviews.merge_failure_modes(slow, slow)
      {:ok, _} = Reviews.merge_failure_modes(slow, wrong)
      {:ok, other} = Reviews.create_failure_mode(%{name: "other"})

      assert {:error, :invalid_merge} =
               Reviews.merge_failure_modes(other, Reviews.get_failure_mode(slow.id))
    end
  end

  describe "split_failure_mode/4" do
    test "moves the chosen traces' tags to an existing mode", %{
      slow: slow,
      wrong: wrong,
      traces: [a, b, _c]
    } do
      assert {:ok, target} = Reviews.split_failure_mode(slow, [b.id], "ana", wrong)
      assert target.id == wrong.id
      assert mode_names(a, "ana") == ["slow", "wrong"]
      assert mode_names(b, "ana") == ["wrong"]
    end

    test "to a new mode by name, only the reviewer's annotations", %{
      slow: slow,
      traces: [a, _b, c]
    } do
      assert {:ok, target} = Reviews.split_failure_mode(slow, [a.id, c.id], "ana", " flaky ")
      assert target.name == "flaky"
      assert mode_names(a, "ana") == ["flaky", "wrong"]
      assert mode_names(c, "ben") == ["slow"]
    end

    test "a blank name or the same mode is an error", %{slow: slow, traces: [a | _]} do
      assert {:error, :blank_name} = Reviews.split_failure_mode(slow, [a.id], "ana", " ")
      assert {:error, :same_mode} = Reviews.split_failure_mode(slow, [a.id], "ana", slow)
      assert mode_names(a, "ana") == ["slow", "wrong"]
    end
  end

  describe "list_mode_traces/2" do
    test "the reviewer's traces tagged with the mode", %{slow: slow, traces: [a, b, _c]} do
      assert Enum.sort(Enum.map(Reviews.list_mode_traces(slow, "ana"), & &1.id)) ==
               Enum.sort([a.id, b.id])
    end
  end
end
