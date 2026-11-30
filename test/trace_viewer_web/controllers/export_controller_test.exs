defmodule TraceViewerWeb.ExportControllerTest do
  use TraceViewerWeb.ConnCase, async: true

  import TraceViewer.Fixtures
  alias TraceViewer.{Reviews, Traces}

  setup %{conn: conn} do
    source = source_fixture()
    kept = trace_fixture(source, %{title: "Kept", project: "p"})
    dropped = trace_fixture(source, %{title: "Dropped", project: "q"})
    {:ok, 1} = Traces.replace_events(kept, [%{seq: 0, kind: :user, content: "Kept"}])

    for trace <- [kept, dropped] do
      {:ok, _} = Reviews.save_annotation(trace, "Ana", %{verdict: :bad, note: "a, \"b\"\nc"})
    end

    conn = init_test_session(conn, %{"reviewer" => "Ana"})
    %{conn: conn, source: source, kept: kept}
  end

  test "annotations CSV: attachment, BOM, filters from the query string", %{
    conn: conn,
    source: source
  } do
    conn = get(conn, ~p"/export/annotations.csv?#{[source: source.id, project: "p"]}")

    assert response_content_type(conn, :csv) =~ "charset=utf-8"
    assert [disposition] = get_resp_header(conn, "content-disposition")
    assert disposition =~ ~r/attachment; filename="annotations-\d{4}-\d{2}-\d{2}\.csv"/

    body = response(conn, 200)
    assert String.starts_with?(body, "﻿\"trace_id\",\"input\"")
    assert body =~ "\"Kept\""
    refute body =~ "Dropped"
    assert body =~ ~s("a, ""b""\nc")
  end

  test "failure-modes CSV", %{conn: conn, source: source} do
    conn = get(conn, ~p"/export/failure-modes.csv?#{[source: source.id]}")
    body = response(conn, 200)
    assert body =~ "\"axial_code\",\"count\",\"share_of_fails\""
    assert body =~ "\"(no mode)\",\"2\",\"1.0\""
  end

  test "traces JSONL, with messages only when asked", %{conn: conn, source: source, kept: kept} do
    params = [source: source.id, project: "p"]

    without = conn |> get(~p"/export/traces.jsonl?#{params}") |> response(200)
    assert [line] = String.split(without, "\n", trim: true)
    assert %{"trace_id" => id} = decoded = Jason.decode!(line)
    assert id == kept.id
    refute Map.has_key?(decoded, "messages")

    with_messages =
      conn |> get(~p"/export/traces.jsonl?#{params ++ [messages: 1]}") |> response(200)

    assert [%{"content" => "Kept"}] = Jason.decode!(with_messages)["messages"]
  end
end
