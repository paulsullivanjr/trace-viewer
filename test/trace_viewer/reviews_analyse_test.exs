defmodule TraceViewer.ReviewsAnalyseTest do
  use TraceViewer.DataCase, async: true

  import TraceViewer.Fixtures
  alias TraceViewer.Reviews

  setup do
    source = source_fixture()
    [a, b, c, d] = for _ <- 1..4, do: trace_fixture(source)
    {:ok, queue} = Reviews.create_queue(%{name: "Q"})
    {:ok, 2} = Reviews.add_traces_to_queue(queue, [a.id, b.id])
    {:ok, slow} = Reviews.create_failure_mode(%{name: "slow"})
    {:ok, wrong} = Reviews.create_failure_mode(%{name: "wrong"})

    {:ok, ann_a} = Reviews.save_annotation(a, "ana", %{verdict: :bad, note: "too slow"})
    {:ok, ann_b} = Reviews.save_annotation(b, "ana", %{verdict: :bad, note: "no tests"})
    {:ok, ann_c} = Reviews.save_annotation(c, "ana", %{verdict: :bad, note: "wrong file"})
    {:ok, _} = Reviews.save_annotation(d, "ana", %{verdict: :good, note: "fine"})
    {:ok, _} = Reviews.save_annotation(c, "ben", %{verdict: :bad, note: "ben's note"})

    {:ok, _} = Reviews.set_failure_modes(ann_a, [slow.id, wrong.id])
    {:ok, _} = Reviews.set_failure_modes(ann_c, [wrong.id])

    %{
      queue: queue,
      slow: slow,
      wrong: wrong,
      ann_a: ann_a,
      ann_b: ann_b,
      ann_c: ann_c,
      traces: [a, b, c, d]
    }
  end

  describe "failure_mode_counts/2" do
    test "counts the reviewer's tags for all traces, most first", %{slow: slow, wrong: wrong} do
      assert %{modes: modes, no_mode: 1} = Reviews.failure_mode_counts(:all, "ana")
      assert [{wrong.id, 2}, {slow.id, 1}] == Enum.map(modes, &{&1.mode.id, &1.count})
    end

    test "only counts traces in the queue", %{queue: queue, slow: slow, wrong: wrong} do
      assert %{modes: modes, no_mode: 1} = Reviews.failure_mode_counts(queue.id, "ana")
      assert [{slow.id, 1}, {wrong.id, 1}] == Enum.map(modes, &{&1.mode.id, &1.count})
    end

    test "a tag on a good trace doesn't count, like the Failure modes page", %{
      traces: [_, _, _, d],
      slow: slow,
      wrong: wrong
    } do
      {:ok, ann_d} = Reviews.save_annotation(d, "ana", %{})
      {:ok, _} = Reviews.set_failure_modes(ann_d, [slow.id])

      assert %{modes: modes, no_mode: 1} = Reviews.failure_mode_counts(:all, "ana")
      assert [{wrong.id, 2}, {slow.id, 1}] == Enum.map(modes, &{&1.mode.id, &1.count})
    end

    test "another reviewer's annotations don't count" do
      assert %{modes: [], no_mode: 1} = Reviews.failure_mode_counts(:all, "ben")
      assert %{modes: [], no_mode: 0} = Reviews.failure_mode_counts(:all, nil)
    end
  end

  describe "bad_notes/2" do
    test "the reviewer's bad notes in scope, ids and text only", %{
      queue: queue,
      ann_a: a,
      ann_b: b,
      ann_c: c
    } do
      assert Enum.sort(Reviews.bad_notes(:all, "ana")) ==
               Enum.sort([{a.id, "too slow"}, {b.id, "no tests"}, {c.id, "wrong file"}])

      assert Enum.sort(Reviews.bad_notes(queue.id, "ana")) ==
               Enum.sort([{a.id, "too slow"}, {b.id, "no tests"}])
    end

    test "skips blank notes", %{traces: [_, b | _]} do
      {:ok, _} = Reviews.save_annotation(b, "ana", %{note: "   "})
      refute Enum.any?(Reviews.bad_notes(:all, "ana"), fn {_, note} -> note =~ "tests" end)
      assert length(Reviews.bad_notes(:all, "ana")) == 2
    end
  end

  describe "suggestions" do
    setup %{queue: queue, ann_a: a, ann_b: b} do
      {:ok, run} = Reviews.create_categorisation(%{queue_id: queue.id})
      {:ok, run} = Reviews.update_categorisation(run, %{status: :done})
      {:ok, s1} = Reviews.add_suggestion(run, %{name: "no tests", annotation_ids: [b.id]})

      {:ok, s2} =
        Reviews.add_suggestion(run, %{
          name: "slow",
          definition: "Too slow",
          annotation_ids: [a.id]
        })

      %{run: run, s1: s1, s2: s2}
    end

    test "accept creates the mode under the given name and tags the annotations", %{
      s1: s1,
      ann_b: b
    } do
      assert {:ok, mode} = Reviews.accept_suggestion(s1, "missing tests")
      assert mode.name == "missing tests"
      assert [%{id: id}] = Reviews.get_annotation(b.trace_id, "ana").failure_modes
      assert id == mode.id
      assert Repo.reload(s1).accepted == true
    end

    test "accept reuses an existing mode with that name and keeps other tags", %{
      s2: s2,
      ann_a: a,
      slow: slow,
      wrong: wrong
    } do
      assert {:ok, mode} = Reviews.accept_suggestion(s2, "slow")
      assert mode.id == slow.id
      ids = Reviews.get_annotation(a.trace_id, "ana").failure_modes |> Enum.map(& &1.id)
      assert Enum.sort(ids) == Enum.sort([slow.id, wrong.id])
    end

    test "accept into an existing mode without a description gives it the definition", %{
      s2: s2,
      slow: slow
    } do
      {:ok, slow} = Reviews.update_failure_mode(slow, %{description: nil})
      assert {:ok, _} = Reviews.accept_suggestion(s2, "slow")
      assert Repo.reload(slow).description == "Too slow"
    end

    test "accept into an existing mode keeps its own description", %{s2: s2, slow: slow} do
      {:ok, slow} = Reviews.update_failure_mode(slow, %{description: "Mine"})
      assert {:ok, _} = Reviews.accept_suggestion(s2, "slow")
      assert Repo.reload(slow).description == "Mine"
    end

    test "accept with a blank name fails and changes nothing", %{s1: s1} do
      assert {:error, _} = Reviews.accept_suggestion(s1, " ")
      assert Repo.reload(s1).accepted == nil
    end

    test "reject changes nothing but the suggestion", %{s1: s1, ann_b: b} do
      assert {:ok, _} = Reviews.reject_suggestion(s1)
      assert Repo.reload(s1).accepted == false
      assert Reviews.get_annotation(b.trace_id, "ana").failure_modes == []
    end

    test "merge unions the ids into the target and rejects the source", %{
      s1: s1,
      s2: s2,
      ann_a: a,
      ann_b: b
    } do
      assert {:ok, into} = Reviews.merge_suggestions(s1, s2)
      assert Enum.sort(into.annotation_ids) == Enum.sort([a.id, b.id])
      assert into.accepted == nil
      assert Repo.reload(s1).accepted == false
      assert Reviews.get_annotation(b.trace_id, "ana").failure_modes == []
    end

    test "latest_categorisation/1 has the last run for the scope with open suggestions", %{
      queue: queue,
      run: run,
      s1: s1
    } do
      {:ok, _} = Reviews.reject_suggestion(s1)
      assert %{id: id, suggestions: [open]} = Reviews.latest_categorisation(queue.id)
      assert id == run.id
      assert open.name == "slow"
      assert Reviews.latest_categorisation(:all) == nil
    end
  end
end
