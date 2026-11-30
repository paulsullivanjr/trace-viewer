defmodule TraceViewerWeb.QueuesLiveManualTest do
  # Not async: it switches the categoriser backend in the app config.
  use TraceViewerWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import TraceViewer.Fixtures
  alias TraceViewer.{Repo, Reviews}
  alias TraceViewer.Reviews.Categorisation

  setup %{conn: conn} do
    previous = Application.get_env(:trace_viewer, :categoriser_backend)
    Application.put_env(:trace_viewer, :categoriser_backend, TraceViewer.Categoriser.Manual)
    on_exit(fn -> Application.put_env(:trace_viewer, :categoriser_backend, previous) end)

    source = source_fixture()
    [a, b] = for _ <- 1..2, do: trace_fixture(source)
    {:ok, ann_a} = Reviews.save_annotation(a, "ana", %{verdict: :bad, note: "unclear ask"})
    {:ok, ann_b} = Reviews.save_annotation(b, "ana", %{verdict: :bad, note: "vague task"})

    %{conn: init_test_session(conn, %{"reviewer" => "ana"}), ann_a: ann_a, ann_b: ann_b}
  end

  defp open_manual(conn) do
    {:ok, view, _} = live(conn, ~p"/queues")
    view |> element("#categorise-button") |> render_click()
    render_async(view)
    view
  end

  test "the note says you paste the prompt into Claude yourself", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/queues")
    assert has_element?(view, "#notes-count", "paste into Claude yourself")
    refute has_element?(view, "#notes-count code")
  end

  test "Categorise shows the full prompt with a copy button, storing nothing", %{
    conn: conn,
    ann_a: a,
    ann_b: b
  } do
    view = open_manual(conn)

    assert has_element?(view, "#manual-prompt", "[#{a.id}] unclear ask")
    assert has_element?(view, "#manual-prompt", "[#{b.id}] vague task")
    assert has_element?(view, "#copy-prompt[phx-hook][data-target='manual-prompt']")
    assert has_element?(view, "#answer-form textarea")
    assert Repo.all(Categorisation) == []
  end

  test "a paste that isn't valid JSON shows the error and keeps the text", %{conn: conn} do
    view = open_manual(conn)

    view |> form("#answer-form", answer: %{text: "[{name: 1}]"}) |> render_submit()

    assert has_element?(view, "#answer-form", "Not valid JSON: unexpected character")
    assert has_element?(view, "#answer-form textarea", "[{name: 1}]")
    refute has_element?(view, "#suggestions")
    assert Repo.all(Categorisation) == []
  end

  test "a valid paste becomes suggestions, nothing tagged yet", %{
    conn: conn,
    ann_a: a,
    ann_b: b
  } do
    view = open_manual(conn)

    answer =
      ~s([{"name": "vague brief", "definition": "Unclear.", "annotation_ids": [#{a.id}, #{b.id}]}])

    view |> form("#answer-form", answer: %{text: answer}) |> render_submit()

    refute has_element?(view, "#manual-panel")
    assert [%{model: "manual", status: :done}] = Repo.all(Categorisation)
    assert [%{id: id}] = Reviews.latest_categorisation(:all).suggestions
    assert has_element?(view, "#suggestion-#{id}", "2 traces")
    assert Reviews.get_annotation(a.trace_id, "ana").failure_modes == []
  end

  test "Cancel closes the panel", %{conn: conn} do
    view = open_manual(conn)
    view |> element("#cancel-manual") |> render_click()
    refute has_element?(view, "#manual-panel")
  end
end
