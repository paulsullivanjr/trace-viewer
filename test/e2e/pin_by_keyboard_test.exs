defmodule TraceViewerWeb.E2E.PinByKeyboardTest do
  use TraceViewerWeb.E2ECase

  alias TraceViewer.{Repo, Reviews}
  alias TraceViewer.Traces.Trace

  setup do
    import_fixtures()
    {:ok, queue} = Reviews.create_queue(%{name: "Pins"})
    trace = Repo.get_by!(Trace, external_id: "tool-errors-0004")
    Reviews.add_traces_to_queue(queue, [trace.id])
    %{queue: queue, trace: trace}
  end

  test "] and [ step through cards, e selects the error card, x pins the selection",
       %{conn: conn, queue: queue, trace: trace} do
    conn
    |> visit_live(~p"/queues/#{queue.id}?trace=#{trace.id}")
    |> key("]")
    |> key("]")
    |> key("]")
    |> key("[")
    |> key("x")
    |> assert_has("#first-problem", text: "step 2")
    |> key("e")
    |> key("x")
    |> assert_has("#first-problem", text: "step 3")
  end
end
