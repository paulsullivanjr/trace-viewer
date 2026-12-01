defmodule TraceViewer.ReviewsTest do
  use TraceViewer.DataCase, async: true

  import TraceViewer.Fixtures
  alias TraceViewer.Reviews

  describe "queues" do
    test "create_queue/1 requires a name" do
      assert {:error, changeset} = Reviews.create_queue(%{})
      assert %{name: _} = errors_on(changeset)
      assert {:ok, queue} = Reviews.create_queue(%{name: "Week 48"})
      assert [%{id: id}] = Reviews.list_queues()
      assert id == queue.id
    end

    test "add_traces_to_queue/2 appends in order and skips duplicates" do
      source = source_fixture()
      [a, b, c] = for _ <- 1..3, do: trace_fixture(source)
      {:ok, queue} = Reviews.create_queue(%{name: "Q"})

      assert {:ok, 2} = Reviews.add_traces_to_queue(queue, [a.id, b.id])
      assert {:ok, 1} = Reviews.add_traces_to_queue(queue, [b.id, c.id, c.id])

      assert Enum.map(Reviews.list_queue_traces(queue), & &1.id) == [a.id, b.id, c.id]
    end

    test "a trace can be in several queues" do
      trace = trace_fixture()
      {:ok, q1} = Reviews.create_queue(%{name: "One"})
      {:ok, q2} = Reviews.create_queue(%{name: "Two"})
      {:ok, 1} = Reviews.add_traces_to_queue(q1, [trace.id])
      {:ok, 1} = Reviews.add_traces_to_queue(q2, [trace.id])

      assert [%{id: id}] = Reviews.list_queue_traces(q2)
      assert id == trace.id
    end
  end

  describe "list_queue_traces/2" do
    test "adds the reviewer's verdict, in queue order" do
      source = source_fixture()
      [a, b, c] = for _ <- 1..3, do: trace_fixture(source)
      {:ok, queue} = Reviews.create_queue(%{name: "Q"})
      {:ok, 3} = Reviews.add_traces_to_queue(queue, [c.id, a.id, b.id])
      {:ok, _} = Reviews.save_annotation(a, "ana", %{verdict: :bad})
      {:ok, _} = Reviews.save_annotation(b, "ben", %{verdict: :good})

      assert Enum.map(Reviews.list_queue_traces(queue, "ana"), &{&1.id, &1.verdict}) ==
               [{c.id, nil}, {a.id, :bad}, {b.id, nil}]

      assert Enum.map(Reviews.list_queue_traces(queue, nil), & &1.verdict) == [nil, nil, nil]
    end
  end

  describe "list_queues/1" do
    test "queues for the source plus queues with no source, newest first" do
      source = source_fixture()
      other = source_fixture(%{root_path: "/other"})
      {:ok, mine} = Reviews.create_queue(%{name: "Mine", source_id: source.id})
      {:ok, any} = Reviews.create_queue(%{name: "Any source"})
      {:ok, _} = Reviews.create_queue(%{name: "Theirs", source_id: other.id})
      {:ok, 1} = Reviews.add_traces_to_queue(mine, [trace_fixture(source).id])

      assert Enum.map(Reviews.list_queues(source.id), & &1.id) |> Enum.sort() ==
               Enum.sort([mine.id, any.id])
    end
  end

  describe "list_queues_with_counts/1" do
    test "size, the reviewer's annotated and bad counts per queue" do
      source = source_fixture()
      [a, b, c, d] = for _ <- 1..4, do: trace_fixture(source)
      {:ok, q1} = Reviews.create_queue(%{name: "Q1"})
      {:ok, q2} = Reviews.create_queue(%{name: "Q2"})
      {:ok, _empty} = Reviews.create_queue(%{name: "Empty"})
      {:ok, 4} = Reviews.add_traces_to_queue(q1, [a.id, b.id, c.id, d.id])
      {:ok, 1} = Reviews.add_traces_to_queue(q2, [a.id])

      {:ok, _} = Reviews.save_annotation(a, "ana", %{verdict: :bad})
      {:ok, _} = Reviews.save_annotation(b, "ana", %{verdict: :good})
      {:ok, _} = Reviews.save_annotation(c, "ana", %{note: "no verdict yet"})
      {:ok, _} = Reviews.save_annotation(d, "ben", %{verdict: :bad})

      counts =
        Map.new(Reviews.list_queues_with_counts("ana"), &{&1.queue.name, Map.delete(&1, :queue)})

      assert counts["Q1"] == %{total: 4, annotated: 2, bad: 1}
      assert counts["Q2"] == %{total: 1, annotated: 1, bad: 1}
      assert counts["Empty"] == %{total: 0, annotated: 0, bad: 0}

      ben =
        Map.new(Reviews.list_queues_with_counts("ben"), &{&1.queue.name, Map.delete(&1, :queue)})

      assert ben["Q1"] == %{total: 4, annotated: 1, bad: 1}
      assert Enum.all?(Reviews.list_queues_with_counts(nil), &(&1.annotated == 0))
    end

    test "most recently updated first" do
      {:ok, old} = Reviews.create_queue(%{name: "Old"})
      {:ok, _new} = Reviews.create_queue(%{name: "New"})
      {:ok, 1} = Reviews.add_traces_to_queue(old, [trace_fixture().id])
      old |> Ecto.Changeset.change(updated_at: ~U[2030-01-01 00:00:00Z]) |> Repo.update!()

      assert [%{queue: %{name: "Old"}}, %{queue: %{name: "New"}}] =
               Reviews.list_queues_with_counts("ana")
    end
  end

  describe "annotations" do
    test "save_annotation/3 creates, then updates the same row" do
      trace = trace_fixture()

      assert {:ok, first} = Reviews.save_annotation(trace, "paul", %{verdict: :bad, note: "x"})
      assert {:ok, second} = Reviews.save_annotation(trace, "paul", %{note: "better note"})

      assert second.id == first.id
      saved = Reviews.get_annotation(trace.id, "paul")
      assert saved.verdict == :bad
      assert saved.note == "better note"
    end

    test "each reviewer gets their own annotation" do
      trace = trace_fixture()
      {:ok, a} = Reviews.save_annotation(trace, "paul", %{verdict: :good})
      {:ok, b} = Reviews.save_annotation(trace, "sam", %{verdict: :bad})
      assert a.id != b.id
    end

    test "get_annotation/2 returns nil when there is none" do
      assert Reviews.get_annotation(trace_fixture().id, "paul") == nil
    end

    test "rejects an unknown verdict or whose" do
      trace = trace_fixture()

      assert {:error, changeset} =
               Reviews.save_annotation(trace, "paul", %{verdict: :meh, whose: :nobody})

      assert %{verdict: _, whose: _} = errors_on(changeset)
    end

    test "set_failure_modes/2 replaces the annotation's modes" do
      trace = trace_fixture()
      {:ok, annotation} = Reviews.save_annotation(trace, "paul", %{verdict: :bad})
      {:ok, m1} = Reviews.create_failure_mode(%{name: "false success"})
      {:ok, m2} = Reviews.create_failure_mode(%{name: "did extra work"})

      {:ok, _} = Reviews.set_failure_modes(annotation, [m1.id, m2.id])
      {:ok, _} = Reviews.set_failure_modes(annotation, [m2.id])

      assert [%{id: id}] = Reviews.get_annotation(trace.id, "paul").failure_modes
      assert id == m2.id
    end
  end

  describe "failure modes" do
    test "names are unique" do
      {:ok, _} = Reviews.create_failure_mode(%{name: "vague brief"})
      assert {:error, changeset} = Reviews.create_failure_mode(%{name: "vague brief"})
      assert %{name: _} = errors_on(changeset)
    end

    test "list_failure_modes/0 keeps creation order, so hotkey numbers don't shift" do
      {:ok, _} = Reviews.create_failure_mode(%{name: "false success"})
      {:ok, _} = Reviews.create_failure_mode(%{name: "did extra work"})

      assert Enum.map(Reviews.list_failure_modes(), & &1.name) ==
               ["false success", "did extra work"]
    end

    test "list_failure_modes/0 hides merged modes" do
      {:ok, keep} = Reviews.create_failure_mode(%{name: "keep"})
      {:ok, gone} = Reviews.create_failure_mode(%{name: "gone"})
      gone |> Ecto.Changeset.change(merged_into_id: keep.id) |> Repo.update!()

      assert Enum.map(Reviews.list_failure_modes(), & &1.name) == ["keep"]
    end
  end

  describe "categorisations" do
    test "create a run for all traces and add a suggestion" do
      assert {:ok, run} = Reviews.create_categorisation(%{model: "sonnet"})
      assert run.status == :running
      assert run.queue_id == nil

      assert {:ok, suggestion} =
               Reviews.add_suggestion(run, %{
                 name: "false success",
                 definition: "Claimed done without checking",
                 annotation_ids: [1, 2]
               })

      assert suggestion.categorisation_id == run.id
      assert suggestion.accepted == nil
    end
  end

  describe "annotating (step 6)" do
    test "toggle_failure_mode/3 adds then removes a tag, creating the annotation" do
      trace = trace_fixture()
      {:ok, mode} = Reviews.create_failure_mode(%{name: "false success"})

      assert {:ok, a} = Reviews.toggle_failure_mode(trace, "ana", mode.id)
      assert Enum.map(a.failure_modes, & &1.id) == [mode.id]
      assert a.verdict == nil

      assert {:ok, a} = Reviews.toggle_failure_mode(trace, "ana", mode.id)
      assert a.failure_modes == []
      assert Reviews.get_annotation(trace.id, "ana").failure_modes == []
    end

    test "toggle_failure_mode/3 keeps the other tags and the verdict" do
      trace = trace_fixture()
      {:ok, m1} = Reviews.create_failure_mode(%{name: "one"})
      {:ok, m2} = Reviews.create_failure_mode(%{name: "two"})
      {:ok, _} = Reviews.save_annotation(trace, "ana", %{verdict: :bad})

      {:ok, _} = Reviews.toggle_failure_mode(trace, "ana", m1.id)
      {:ok, a} = Reviews.toggle_failure_mode(trace, "ana", m2.id)

      assert a.verdict == :bad
      assert a.failure_modes |> Enum.map(& &1.id) |> Enum.sort() == [m1.id, m2.id]
    end

    test "whose_options/1 depends on the source kind" do
      assert Reviews.whose_options(:claude_code) == [
               :claude_work,
               :claude_review_missed,
               :not_claude
             ]

      assert Reviews.whose_options(:harness) == [:model, :harness, :task]
      assert Reviews.whose_options(:eval_runs) == [:model, :harness, :task]
    end

    test "next_whose/2 cycles none -> each option -> none" do
      assert Reviews.next_whose(:claude_code, nil) == :claude_work
      assert Reviews.next_whose(:claude_code, :claude_work) == :claude_review_missed
      assert Reviews.next_whose(:claude_code, :not_claude) == nil
      assert Reviews.next_whose(:harness, :task) == nil
      # a value from the other kind's list starts the cycle again
      assert Reviews.next_whose(:harness, :claude_work) == :model
    end

    test "neighbour/3 moves through the list and stops at the ends" do
      traces = [%{id: 1}, %{id: 2}, %{id: 3}]
      assert Reviews.neighbour(traces, 2, :next).id == 3
      assert Reviews.neighbour(traces, 2, :prev).id == 1
      assert Reviews.neighbour(traces, 3, :next) == nil
      assert Reviews.neighbour(traces, 1, :prev) == nil
      assert Reviews.neighbour(traces, 99, :next) == nil
    end

    test "next_unannotated/2 finds the next trace with no verdict, wrapping round" do
      traces = [
        %{id: 1, verdict: nil},
        %{id: 2, verdict: :good},
        %{id: 3, verdict: :skip},
        %{id: 4, verdict: nil}
      ]

      assert Reviews.next_unannotated(traces, 1).id == 4
      assert Reviews.next_unannotated(traces, 4).id == 1
      assert Reviews.next_unannotated(traces, 2).id == 4
      assert Reviews.next_unannotated([%{id: 1, verdict: nil}], 1) == nil
      assert Reviews.next_unannotated([%{id: 1, verdict: :bad}], 1) == nil
    end
  end

  describe "toggle_first_problem/3 (step 7)" do
    setup do
      trace = trace_fixture()

      {:ok, 2} =
        TraceViewer.Traces.replace_events(trace, [
          %{seq: 0, kind: :user},
          %{seq: 1, kind: :assistant}
        ])

      [e0, e1] = TraceViewer.Traces.list_events(trace)
      %{trace: trace, e0: e0, e1: e1}
    end

    test "pins, moves the pin, and unpins the pinned event", %{trace: t, e0: e0, e1: e1} do
      assert {:ok, _} = Reviews.toggle_first_problem(t, "ana", e0.id)
      assert Reviews.get_annotation(t.id, "ana").first_problem_event.id == e0.id

      assert {:ok, _} = Reviews.toggle_first_problem(t, "ana", e1.id)
      assert Reviews.get_annotation(t.id, "ana").first_problem_event.seq == 1

      assert {:ok, _} = Reviews.toggle_first_problem(t, "ana", e1.id)
      assert Reviews.get_annotation(t.id, "ana").first_problem_event == nil
    end

    test "keeps the rest of the annotation", %{trace: t, e0: e0} do
      {:ok, _} = Reviews.save_annotation(t, "ana", %{verdict: :bad, note: "n"})
      {:ok, _} = Reviews.toggle_first_problem(t, "ana", e0.id)
      assert %{verdict: :bad, note: "n"} = Reviews.get_annotation(t.id, "ana")
    end

    test "refuses an event from another trace", %{trace: t} do
      other = trace_fixture()
      {:ok, 1} = TraceViewer.Traces.replace_events(other, [%{seq: 0, kind: :user}])
      [theirs] = TraceViewer.Traces.list_events(other)

      assert {:error, :not_found} = Reviews.toggle_first_problem(t, "ana", theirs.id)
      assert Reviews.get_annotation(t.id, "ana") == nil
    end
  end
end
