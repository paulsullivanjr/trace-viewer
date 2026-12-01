defmodule TraceViewerWeb.E2E.ImportTest do
  use TraceViewerWeb.E2ECase

  alias TraceViewer.{Repo, Reviews}
  alias TraceViewer.Traces.Trace

  test "import from the Import page, then re-import: no duplicates, annotation kept",
       %{conn: conn} do
    clear_tables()
    %{claude_code: source} = add_sources()

    conn =
      conn
      |> visit_live(~p"/import")
      |> click_button("#import-#{source.id}", "Import now")
      |> assert_has("#import-result-#{source.id}", text: "28 new")

    trace = Repo.get_by!(Trace, external_id: "plain-0001")
    {:ok, _} = Reviews.save_annotation(trace, "e2e", %{verdict: :bad, note: "keep me"})

    conn
    |> click_button("#import-#{source.id}", "Import now")
    |> assert_has("#import-result-#{source.id}", text: "28 unchanged")

    assert Repo.aggregate(Trace, :count) == 28
    assert %{verdict: :bad, note: "keep me"} = Reviews.get_annotation(trace.id, "e2e")
  end
end
