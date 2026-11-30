defmodule TraceViewerWeb.TracesLiveTest do
  use TraceViewerWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import TraceViewer.Fixtures
  alias TraceViewer.{Reviews, Traces}

  setup %{conn: conn} do
    source = source_fixture(%{name: "Claude Code"})
    %{conn: init_test_session(conn, %{"reviewer" => "ana"}), source: source}
  end

  defp make_trace(source, attrs),
    do: trace_fixture(source, Map.put_new(attrs, :started_at, DateTime.utc_now(:second)))

  defp traces_path(source, params \\ %{}), do: ~p"/traces?#{Map.put(params, "source", source.id)}"

  defp item_count(view),
    do:
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("#traces > [id^='traces-']")
      |> Enum.count()

  describe "without a source" do
    test "asks for one and lists nothing", %{conn: conn, source: s} do
      make_trace(s, %{title: "hidden until a source is chosen"})
      {:ok, view, _html} = live(conn, ~p"/traces")

      assert has_element?(view, "#choose-source")
      assert has_element?(view, "#source-#{s.id}")
      refute has_element?(view, "#traces")
    end

    test "an unknown source id is treated as none", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/traces?source=999999")
      assert has_element?(view, "#choose-source")
    end

    test "choosing a source patches the URL", %{conn: conn, source: s} do
      {:ok, view, _html} = live(conn, ~p"/traces")
      view |> element("#source-#{s.id}") |> render_click()
      assert_patch(view, traces_path(s))
    end
  end

  describe "with a source" do
    test "shows that source's traces as cards with a status mark", %{conn: conn, source: s} do
      good =
        make_trace(s, %{title: "Add flags table", project: "flag-service", flags: [:tool_error]})

      plain = make_trace(s, %{title: "Seed data script"})
      make_trace(source_fixture(%{root_path: "/other"}), %{title: "other source"})
      {:ok, _} = Reviews.save_annotation(good, "ana", %{verdict: :good})

      {:ok, view, _html} = live(conn, traces_path(s))

      assert has_element?(view, "#traces-#{good.id}", "Add flags table")
      assert has_element?(view, "#traces-#{good.id}", "flag-service")
      assert has_element?(view, "#traces-#{good.id} [data-status='good']")
      assert has_element?(view, "#traces-#{good.id} [data-flag='tool_error']")
      assert has_element?(view, "#traces-#{plain.id} [data-status='none']")
      assert item_count(view) == 2
    end

    test "status marks belong to the current reviewer", %{conn: conn, source: s} do
      t = make_trace(s, %{title: "t"})
      {:ok, _} = Reviews.save_annotation(t, "ben", %{verdict: :bad})

      {:ok, view, _html} = live(conn, traces_path(s))
      assert has_element?(view, "#traces-#{t.id} [data-status='none']")
    end

    test "with no reviewer name, everything shows as not annotated and asks for a name",
         %{source: s} do
      t = make_trace(s, %{title: "t"})
      {:ok, _} = Reviews.save_annotation(t, "ana", %{verdict: :good})

      {:ok, view, _html} = live(build_conn(), traces_path(s))
      assert has_element?(view, "#set-reviewer")
      assert has_element?(view, "#traces-#{t.id} [data-status='none']")
    end
  end

  describe "filters live in the URL" do
    test "status buttons toggle", %{conn: conn, source: s} do
      bad = make_trace(s, %{title: "bad one"})
      make_trace(s, %{title: "unrated"})
      {:ok, _} = Reviews.save_annotation(bad, "ana", %{verdict: :bad})

      {:ok, view, _html} = live(conn, traces_path(s))
      view |> element("#status-bad") |> render_click()
      assert_patch(view, traces_path(s, %{"status" => "bad"}))
      assert item_count(view) == 1

      view |> element("#status-bad") |> render_click()
      assert_patch(view, traces_path(s))
      assert item_count(view) == 2
    end

    test "flags toggle on and off", %{conn: conn, source: s} do
      make_trace(s, %{title: "flagged", flags: [:correction]})
      make_trace(s, %{title: "clean"})

      {:ok, view, _html} = live(conn, traces_path(s))
      view |> element("#flag-correction") |> render_click()
      assert_patch(view, traces_path(s, %{"flags" => "correction"}))
      assert item_count(view) == 1

      view |> element("#flag-correction") |> render_click()
      assert_patch(view, traces_path(s))
    end

    test "project, sort and custom dates come from the filter form", %{conn: conn, source: s} do
      make_trace(s, %{title: "shop", project: "shop"})
      make_trace(s, %{title: "flags", project: "flags"})

      {:ok, view, _html} = live(conn, traces_path(s))
      view |> form("#filter-form", filters: %{project: "shop", sort: "oldest"}) |> render_change()

      assert_patch(view, traces_path(s, %{"project" => "shop", "sort" => "oldest"}))
      assert item_count(view) == 1
    end

    test "condition comes from the filter form, shown only when runs have one", %{
      conn: conn,
      source: s
    } do
      {:ok, view, _html} = live(conn, traces_path(s))
      refute has_element?(view, "#filter-form select[name='filters[condition]']")

      make_trace(s, %{title: "with", metadata: %{"condition" => "with skill"}})
      make_trace(s, %{title: "without", metadata: %{"condition" => "without"}})

      {:ok, view, _html} = live(conn, traces_path(s))
      view |> form("#filter-form", filters: %{condition: "without"}) |> render_change()

      assert_patch(view, traces_path(s, %{"condition" => "without"}))
      assert item_count(view) == 1
    end

    test "date buttons", %{conn: conn, source: s} do
      make_trace(s, %{title: "recent"})

      make_trace(s, %{
        title: "old",
        started_at: DateTime.add(DateTime.utc_now(:second), -40, :day)
      })

      {:ok, view, _html} = live(conn, traces_path(s))
      view |> element("#dates-7d") |> render_click()
      assert_patch(view, traces_path(s, %{"dates" => "7d"}))
      assert item_count(view) == 1

      view |> element("#dates-custom") |> render_click()
      assert has_element?(view, "#filter-form input[name='filters[from]']")
    end

    test "search", %{conn: conn, source: s} do
      make_trace(s, %{title: "Add migration for flags"})
      make_trace(s, %{title: "Fix counter"})

      {:ok, view, _html} = live(conn, traces_path(s))
      view |> form("#trace-search", %{q: "migration"}) |> render_change()

      assert_patch(view, traces_path(s, %{"q" => "migration"}))
      assert item_count(view) == 1
    end

    test "toggling a filter keeps the search and the other filters", %{conn: conn, source: s} do
      {:ok, view, _html} =
        live(conn, traces_path(s, %{"q" => "migration", "flags" => "correction"}))

      view |> element("#status-good") |> render_click()

      assert_patch(
        view,
        traces_path(s, %{"q" => "migration", "flags" => "correction", "status" => "good"})
      )

      view |> element("#dates-30d") |> render_click()

      assert_patch(
        view,
        traces_path(s, %{
          "q" => "migration",
          "flags" => "correction",
          "status" => "good",
          "dates" => "30d"
        })
      )
    end

    test "reset keeps only the source", %{conn: conn, source: s} do
      {:ok, view, _html} =
        live(conn, traces_path(s, %{"status" => "bad", "q" => "x", "sort" => "oldest"}))

      view |> element("#reset-filters") |> render_click()
      assert_patch(view, traces_path(s))
    end

    test "a hand-edited URL with bad values still loads", %{conn: conn, source: s} do
      make_trace(s, %{title: "t"})

      {:ok, view, _html} =
        live(
          conn,
          traces_path(s, %{"status" => "nope", "sort" => "x", "flags" => "bogus", "from" => "y"})
        )

      assert item_count(view) == 1
    end
  end

  describe "header badges" do
    test "total and annotated; no good rate under 10 rated", %{conn: conn, source: s} do
      [a, b | _] = for i <- 1..4, do: make_trace(s, %{title: "t#{i}"})
      {:ok, _} = Reviews.save_annotation(a, "ana", %{verdict: :good})
      {:ok, _} = Reviews.save_annotation(b, "ana", %{verdict: :skip})

      {:ok, view, _html} = live(conn, traces_path(s))
      assert view |> element("#badge-total") |> render() =~ "4 traces"
      assert view |> element("#badge-annotated") |> render() =~ "2 annotated"
      refute has_element?(view, "#badge-good-rate")
    end

    test "good rate with its 95% interval once 10+ are rated", %{conn: conn, source: s} do
      traces = for i <- 1..10, do: make_trace(s, %{title: "t#{i}"})

      for {t, i} <- Enum.with_index(traces) do
        {:ok, _} = Reviews.save_annotation(t, "ana", %{verdict: if(i < 7, do: :good, else: :bad)})
      end

      {:ok, view, _html} = live(conn, traces_path(s))
      assert view |> element("#badge-good-rate") |> render() =~ "Good rate 70% (95% CI 40–89%)"
    end
  end

  describe "pagination" do
    test "loads the next page at the bottom of the list", %{conn: conn, source: s} do
      for i <- 1..55,
          do:
            make_trace(s, %{
              title: "t#{i}",
              started_at: DateTime.add(~U[2026-11-01 00:00:00Z], i, :hour)
            })

      {:ok, view, _html} = live(conn, traces_path(s))
      assert item_count(view) == 50
      assert has_element?(view, "#traces[phx-viewport-bottom]")

      render_hook(view, "load_more", %{})
      assert item_count(view) == 55
      refute has_element?(view, "#traces[phx-viewport-bottom]")
    end
  end

  test "searching event content finds the trace", %{conn: conn, source: s} do
    t = make_trace(s, %{title: "Something"})

    {:ok, _} =
      Traces.replace_events(t, [
        %{seq: 0, kind: :tool_result, content: "Postgrex connection refused"}
      ])

    {:ok, view, _html} = live(conn, traces_path(s, %{"q" => "postgrex"}))
    assert has_element?(view, "#traces-#{t.id}")
  end
end
