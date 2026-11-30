defmodule TraceViewer.CategoriserTest do
  use TraceViewer.DataCase, async: true

  import TraceViewer.Fixtures
  alias TraceViewer.{Categoriser, Reviews}
  alias TraceViewer.Categoriser.{ClaudeCli, Manual}
  alias TraceViewer.Reviews.Categorisation

  describe "backends" do
    test "the test config uses ClaudeCli (the fake claude)" do
      assert Categoriser.backend() == ClaudeCli
      assert ClaudeCli.available?()
    end

    test "with no backend configured: ClaudeCli if claude is on the PATH, else Manual" do
      assert Categoriser.default_backend(true) == ClaudeCli
      assert Categoriser.default_backend(false) == Manual
    end

    test "Manual asks nobody" do
      assert Manual.ask("anything") == :manual
      assert Manual.model() == "manual"
    end
  end

  describe "prompt/1" do
    test "has each note with its annotation id, and asks for JSON groups" do
      prompt = Categoriser.prompt([{7, "too slow"}, {9, "line one\nline two"}])
      assert prompt =~ "\n[7] too slow\n"
      assert prompt =~ "\n[9] line one line two\n"
      assert prompt =~ "annotation_ids"
    end
  end

  describe "parse/2" do
    test "reads the JSON array, even inside a code fence" do
      output = """
      Sure:
      ```json
      [{"name": "slow", "definition": "Took too long.", "annotation_ids": [1, 2]}]
      ```
      """

      assert {:ok, [%{name: "slow", definition: "Took too long.", annotation_ids: [1, 2]}]} =
               Categoriser.parse(output, [1, 2, 3])
    end

    test "drops ids that weren't sent and groups without a name" do
      output =
        ~s([{"name": "a", "annotation_ids": [1, 99]}, {"name": " ", "annotation_ids": [2]}])

      assert {:ok, [%{name: "a", definition: nil, annotation_ids: [1]}]} =
               Categoriser.parse(output, [1, 2])
    end

    test "clear errors for answers that aren't a JSON list of named groups" do
      assert {:error, "No JSON list found" <> _} = Categoriser.parse("no idea", [1])
      assert {:error, "No JSON list found" <> _} = Categoriser.parse(~s({"name": "x"}), [1])

      assert {:error, message} = Categoriser.parse(~s(Here: [{"name": "a",}]), [1])
      assert message =~ "Not valid JSON: unexpected character at position 20"
      assert message =~ ~s(near: [{"name": "a",}])

      assert {:error, "Not valid JSON: it ends too early." <> _} =
               Categoriser.parse(~s([{"name": ["a"]), [1])

      assert {:error, "The JSON is not a list of groups" <> _} =
               Categoriser.parse(~s(["slow", "vague"]), [1])

      assert {:error, "None of the groups has a name."} =
               Categoriser.parse(~s([{"name": " "}, {"definition": "x"}]), [1])
    end
  end

  describe "run/2 (with the fake claude)" do
    setup do
      source = source_fixture()
      [a, b] = for _ <- 1..2, do: trace_fixture(source)
      {:ok, queue} = Reviews.create_queue(%{name: "Q"})
      {:ok, 1} = Reviews.add_traces_to_queue(queue, [a.id])
      {:ok, ann_a} = Reviews.save_annotation(a, "ana", %{verdict: :bad, note: "unclear ask"})
      {:ok, ann_b} = Reviews.save_annotation(b, "ana", %{verdict: :bad, note: "vague task"})
      %{queue: queue, ann_a: ann_a, ann_b: ann_b, b: b}
    end

    test "stores the run and its suggestions for the scope", %{queue: queue, ann_a: a, ann_b: b} do
      assert {:ok, run} = Categoriser.run(:all, "ana")
      assert run.status == :done
      assert run.queue_id == nil
      assert run.model == "claude -p"
      assert run.raw_output =~ "vague brief"
      assert [%{name: "vague brief", annotation_ids: ids, accepted: nil}] = run.suggestions
      assert Enum.sort(ids) == Enum.sort([a.id, b.id])

      assert {:ok, run} = Categoriser.run(queue.id, "ana")
      assert run.queue_id == queue.id
      assert [%{annotation_ids: [a_id]}] = run.suggestions
      assert a_id == a.id
    end

    test "nothing is tagged by running", %{ann_a: a} do
      {:ok, _} = Categoriser.run(:all, "ana")
      assert Reviews.get_annotation(a.trace_id, "ana").failure_modes == []
    end

    test "a failing claude marks the run failed", %{b: b} do
      {:ok, _} = Reviews.save_annotation(b, "ana", %{note: "FAIL please"})
      assert {:error, message} = Categoriser.run(:all, "ana")
      assert message =~ "fake claude failed"
      assert [%{status: :failed}] = Repo.all(TraceViewer.Reviews.Categorisation)
    end

    test "no bad notes, no run" do
      assert {:error, :no_notes} = Categoriser.run(:all, "ben")
      assert Repo.all(Categorisation) == []
    end
  end

  describe "the Manual backend" do
    setup do
      source = source_fixture()
      [a, b] = for _ <- 1..2, do: trace_fixture(source)
      {:ok, queue} = Reviews.create_queue(%{name: "Q"})
      {:ok, 1} = Reviews.add_traces_to_queue(queue, [a.id])
      {:ok, ann_a} = Reviews.save_annotation(a, "ana", %{verdict: :bad, note: "unclear ask"})
      {:ok, ann_b} = Reviews.save_annotation(b, "ana", %{verdict: :bad, note: "vague task"})
      %{queue: queue, ann_a: ann_a, ann_b: ann_b}
    end

    test "run gives back the prompt and stores nothing", %{queue: queue, ann_a: a} do
      assert {:manual, request} = Categoriser.run(queue.id, "ana", Manual)
      assert request.scope == queue.id
      assert request.annotation_ids == [a.id]
      assert request.prompt =~ "[#{a.id}] unclear ask"
      refute request.prompt =~ "vague task"
      assert Repo.all(Categorisation) == []
    end

    test "a valid pasted answer becomes a stored run with suggestions", %{ann_a: a, ann_b: b} do
      {:manual, request} = Categoriser.run(:all, "ana", Manual)

      answer =
        ~s([{"name": "vague brief", "definition": "Unclear.", "annotation_ids": [#{a.id}, #{b.id}, 999]}])

      assert {:ok, run} = Categoriser.save_answer(request, answer)
      assert %{status: :done, model: "manual", queue_id: nil, raw_output: ^answer} = run
      assert [%{name: "vague brief", annotation_ids: ids}] = run.suggestions
      assert Enum.sort(ids) == Enum.sort([a.id, b.id])
      assert Reviews.get_annotation(a.trace_id, "ana").failure_modes == []
    end

    test "an invalid paste is an error and stores nothing" do
      {:manual, request} = Categoriser.run(:all, "ana", Manual)
      assert {:error, "Not valid JSON" <> _} = Categoriser.save_answer(request, "[{name: 1}]")
      assert Repo.all(Categorisation) == []
    end
  end
end
