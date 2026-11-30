defmodule TraceViewerWeb.DefaultReviewerTest do
  # Changes app config, so not async.
  use TraceViewerWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import TraceViewer.Fixtures
  alias TraceViewer.Reviews

  setup do
    Application.put_env(:trace_viewer, :default_reviewer, "dev-from-git")
    on_exit(fn -> Application.put_env(:trace_viewer, :default_reviewer, nil) end)
    %{source: source_fixture()}
  end

  test "with no name chosen, the machine's name is used and nothing asks for one",
       %{conn: conn, source: s} do
    t = trace_fixture(s, %{title: "t"})
    {:ok, _} = Reviews.save_annotation(t, "dev-from-git", %{verdict: :good})

    {:ok, view, _html} = live(conn, ~p"/traces?source=#{s.id}")
    assert has_element?(view, "#reviewer-name", "dev-from-git")
    refute has_element?(view, "#set-reviewer")
    assert has_element?(view, "#traces-#{t.id} [data-status='good']")
  end

  test "a name chosen with change still wins", %{conn: conn, source: s} do
    conn = init_test_session(conn, %{"reviewer" => "ana"})
    {:ok, view, _html} = live(conn, ~p"/traces?source=#{s.id}")
    assert has_element?(view, "#reviewer-name", "ana")
  end
end
