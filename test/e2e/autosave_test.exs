defmodule TraceViewerWeb.E2E.AutosaveTest do
  use TraceViewerWeb.E2ECase

  alias TraceViewer.{Repo, Reviews}
  alias TraceViewer.Traces.Trace

  test "verdict, note and ideal output survive a reload", %{conn: conn} do
    import_fixtures()
    {:ok, queue} = Reviews.create_queue(%{name: "Autosave"})
    trace = Repo.get_by!(Trace, external_id: "plain-0001")
    Reviews.add_traces_to_queue(queue, [trace.id])

    conn
    |> visit_live(~p"/queues/#{queue.id}?trace=#{trace.id}")
    |> key("b")
    |> assert_has("#verdict-bad[aria-pressed=true]")
    |> key("n")
    |> type("#annotation_note", "Line one\nline two")
    |> press("#annotation_note", "Escape")
    |> key("i")
    |> type("#annotation_ideal_output", "Stop and ask")
    |> press("#annotation_ideal_output", "Escape")
    |> assert_has("#saved")
    |> reload_page()
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#verdict-bad[aria-pressed=true]")
    |> assert_has("#annotation_note", value: "Line one\nline two")
    |> assert_has("#annotation_ideal_output", value: "Stop and ask")
  end

  test "a note typed just before a reload is kept", %{conn: conn} do
    import_fixtures()
    {:ok, queue} = Reviews.create_queue(%{name: "Autosave"})
    trace = Repo.get_by!(Trace, external_id: "plain-0001")
    Reviews.add_traces_to_queue(queue, [trace.id])

    conn
    |> visit_live(~p"/queues/#{queue.id}?trace=#{trace.id}")
    |> key("n")
    |> type("#annotation_note", "reloaded at once")
    # No esc, no pause: reload while the field still has focus.
    |> reload_page()
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#annotation_note", value: "reloaded at once")
  end
end
