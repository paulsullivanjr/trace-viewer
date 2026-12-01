defmodule TraceViewerWeb.E2E.ExportTest do
  use TraceViewerWeb.E2ECase

  alias TraceViewer.{Repo, Reviews}
  alias TraceViewer.Traces.Trace

  @header ~s("trace_id","input","context","output","pass_fail","open_code","axial_code",) <>
            ~s("ideal_output","judge_label","judge_critique","whose","first_problem","flags",) <>
            ~s("outcome","queues")

  test "annotations CSV: BOM, column order, a tricky note in one cell", %{conn: conn} do
    %{claude_code: source} = import_fixtures()
    trace = Repo.get_by!(Trace, external_id: "plain-0001")
    note = ~s(Said "done", but tests, seeds, and docs failed;\nsee step 3)
    {:ok, _} = Reviews.save_annotation(trace, "e2e", %{verdict: :bad, note: note})

    conn
    |> visit_live(~p"/traces?source=#{source.id}")
    |> click_link("Annotations CSV")
    |> assert_download(fn download ->
      assert "﻿" <> csv = download.content
      [header | _] = String.split(csv, "\r\n")
      assert header == @header

      escaped = String.replace(note, ~s("), ~s(""))
      assert csv =~ ~s("#{trace.id}","Add a counter to the home page")
      assert csv =~ ~s("fail","#{escaped}")
    end)
  end
end
