defmodule TraceViewer.AnalysisRowsTest do
  use TraceViewer.DataCase, async: true

  import TraceViewer.Fixtures
  alias TraceViewer.{Analysis, Reviews}
  alias TraceViewer.Traces.Filters

  setup do
    source = source_fixture()
    other = source_fixture(%{root_path: "/other"})
    started = ~U[2026-11-25 12:00:00Z]

    bad = trace_fixture(source, %{project: "p", model: "opus", started_at: started})
    good = trace_fixture(other, %{project: "q", started_at: started})
    skipped = trace_fixture(source, %{project: "p"})
    _unrated = trace_fixture(source, %{project: "p"})

    {:ok, slow} = Reviews.create_failure_mode(%{name: "slow"})
    {:ok, old} = Reviews.create_failure_mode(%{name: "old"})
    {:ok, ann} = Reviews.save_annotation(bad, "ana", %{verdict: :bad, whose: :claude_work})
    {:ok, _} = Reviews.set_failure_modes(ann, [slow.id, old.id])
    {:ok, _} = Reviews.save_annotation(good, "ana", %{verdict: :good})
    {:ok, _} = Reviews.save_annotation(skipped, "ana", %{verdict: :skip})
    {:ok, _} = Reviews.save_annotation(good, "ben", %{verdict: :bad})

    # A merged mode drops out of counts.
    old |> Ecto.Changeset.change(merged_into_id: slow.id) |> Repo.update!()

    %{source: source, bad: bad, good: good, slow: slow}
  end

  test "one row per trace the reviewer rated good or bad", %{bad: bad, good: good, slow: slow} do
    rows = Analysis.rows(%Filters{}, "ana")

    assert Enum.sort_by(rows, & &1.trace_id) == [
             %{
               trace_id: bad.id,
               verdict: :bad,
               whose: :claude_work,
               project: "p",
               source_id: bad.source_id,
               model: "opus",
               week: ~D[2026-11-23],
               mode_ids: [slow.id]
             },
             %{
               trace_id: good.id,
               verdict: :good,
               whose: nil,
               project: "q",
               source_id: good.source_id,
               model: nil,
               week: ~D[2026-11-23],
               mode_ids: []
             }
           ]
  end

  test "scope by source, project and queue", %{source: source, bad: bad, good: good} do
    assert [%{trace_id: id}] = Analysis.rows(%Filters{source: source.id}, "ana")
    assert id == bad.id

    assert [%{trace_id: id}] = Analysis.rows(%Filters{project: "q"}, "ana")
    assert id == good.id

    {:ok, queue} = Reviews.create_queue(%{name: "Q"})
    {:ok, 1} = Reviews.add_traces_to_queue(queue, [good.id])
    assert [%{trace_id: id}] = Analysis.rows(%Filters{queue: queue.id}, "ana")
    assert id == good.id
  end

  test "only the reviewer's annotations", %{good: good} do
    assert [%{trace_id: id, verdict: :bad}] = Analysis.rows(%Filters{}, "ben")
    assert id == good.id
    assert Analysis.rows(%Filters{}, nil) == []
  end
end
