defmodule TraceViewerWeb.E2E.KeyboardAnnotationTest do
  use TraceViewerWeb.E2ECase

  alias TraceViewer.{Repo, Reviews}
  alias TraceViewer.Traces.Trace

  setup do
    import_fixtures()
    {:ok, mode} = Reviews.create_failure_mode(%{name: "false success"})
    {:ok, queue} = Reviews.create_queue(%{name: "Keyboard"})

    traces =
      for id <- ["tool-errors-0004", "plain-0001", "correction-0003"],
          do: Repo.get_by!(Trace, external_id: id)

    Reviews.add_traces_to_queue(queue, Enum.map(traces, & &1.id))
    %{queue: queue, mode: mode, traces: traces}
  end

  test "a whole annotation by keyboard", %{conn: conn, queue: queue, mode: mode, traces: traces} do
    [first, second, third] = traces

    conn
    |> visit_live(~p"/queues/#{queue.id}?trace=#{first.id}")
    |> assert_has("#trace-title", text: first.title)
    |> key("g")
    |> assert_has("#verdict-good[aria-pressed=true]")
    |> key("s")
    |> assert_has("#verdict-skip[aria-pressed=true]")
    |> key("b")
    |> assert_has("#verdict-bad[aria-pressed=true]")
    |> key("1")
    |> assert_has("#mode-#{mode.id}[aria-pressed=true]")
    |> key("w")
    |> assert_has("#annotation_whose", value: "claude_work")
    |> key("n")
    # Hotkey letters typed into the note must not fire.
    |> type("#annotation_note", "Claimed done; gbs 1 w")
    |> press("#annotation_note", "Escape")
    |> assert_has("#saved")
    |> assert_has("#verdict-bad[aria-pressed=true]")
    |> key("j")
    |> assert_has("#trace-title", text: second.title)
    |> key("g")
    |> assert_has("#verdict-good[aria-pressed=true]")
    |> key("k")
    |> assert_has("#trace-title", text: first.title)
    |> key("u")
    |> assert_has("#trace-title", text: third.title)

    assert %{verdict: :bad, whose: :claude_work, note: "Claimed done; gbs 1 w"} =
             Reviews.get_annotation(first.id, "e2e") |> Repo.preload(:failure_modes)

    assert [%{id: mode_id}] =
             Reviews.get_annotation(first.id, "e2e")
             |> Repo.preload(:failure_modes)
             |> Map.fetch!(:failure_modes)

    assert mode_id == mode.id
    assert %{verdict: :good} = Reviews.get_annotation(second.id, "e2e")
  end
end
