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
end
