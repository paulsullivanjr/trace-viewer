defmodule TraceViewerWeb.E2E.AddToQueueTest do
  use TraceViewerWeb.E2ECase

  alias TraceViewer.{Repo, Reviews}
  alias TraceViewer.Reviews.Queue

  test "select with space, q to a new queue, then q to it again without duplicates",
       %{conn: conn} do
    %{claude_code: source} = import_fixtures()

    conn =
      conn
      |> visit_live(~p"/traces?source=#{source.id}")
      |> assert_has("#traces [data-trace]", count: 28)
      |> key("j")
      |> key(" ")
      |> key("j")
      |> key(" ")
      |> key("q")
      |> type("#new_queue_name", "Smoke queue")
      |> press("#new_queue_name", "Enter")
      |> assert_has("[role=alert]", text: "Added 2 traces to Smoke queue")

    queue = Repo.get_by!(Queue, name: "Smoke queue")

    # The first two again, plus a third: only the third is new.
    conn
    |> key("j")
    |> key(" ")
    |> key("j")
    |> key(" ")
    |> key("j")
    |> key(" ")
    |> key("q")
    |> click_button("#add-to-queue-#{queue.id}", "Smoke queue")
    |> assert_has("[role=alert]", text: "Added 1 trace to Smoke queue (2 were already in it)")
    |> visit(~p"/queues")
    |> assert_has("#queues", text: "3 traces")

    assert length(Reviews.list_queue_traces(queue)) == 3
  end
end
