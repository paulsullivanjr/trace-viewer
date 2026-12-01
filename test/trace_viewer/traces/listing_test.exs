defmodule TraceViewer.Traces.ListingTest do
  use TraceViewer.DataCase, async: true

  import TraceViewer.Fixtures
  alias TraceViewer.{Reviews, Traces}
  alias TraceViewer.Traces.Filters

  @now ~U[2026-11-30 12:00:00Z]

  setup do
    source = source_fixture()
    other = source_fixture(%{root_path: "/other"})
    %{source: source, other: other}
  end

  defp trace(source, attrs) do
    attrs = Map.put_new(attrs, :started_at, @now)
    trace_fixture(source, attrs)
  end

  defp days_ago(n), do: DateTime.add(@now, -n * 86_400)

  defp list(source, params \\ %{}, opts \\ []) do
    filters = Filters.parse(Map.put(params, "source", to_string(source.id)))
    reviewer = Keyword.get(opts, :reviewer, "ana")
    {rows, _cursor} = Traces.list_traces(filters, reviewer, Keyword.merge([now: @now], opts))
    rows
  end

  defp titles(rows), do: Enum.map(rows, & &1.title)

  describe "list_traces/3 filters" do
    test "only the chosen source", %{source: s, other: o} do
      trace(s, %{title: "mine"})
      trace(o, %{title: "other"})
      assert titles(list(s)) == ["mine"]
    end

    test "annotation status and verdict are the reviewer's own", %{source: s} do
      good = trace(s, %{title: "good", started_at: days_ago(1)})
      bad = trace(s, %{title: "bad", started_at: days_ago(2)})
      note_only = trace(s, %{title: "note only", started_at: days_ago(3)})
      trace(s, %{title: "none", started_at: days_ago(4)})
      {:ok, _} = Reviews.save_annotation(good, "ana", %{verdict: :good})
      {:ok, _} = Reviews.save_annotation(bad, "ana", %{verdict: :bad})
      {:ok, _} = Reviews.save_annotation(note_only, "ana", %{note: "hmm"})
      {:ok, _} = Reviews.save_annotation(note_only, "ben", %{verdict: :good})

      assert titles(list(s, %{"status" => "annotated"})) == ["good", "bad"]
      assert titles(list(s, %{"status" => "unannotated"})) == ["note only", "none"]
      assert titles(list(s, %{"status" => "good"})) == ["good"]
      assert titles(list(s, %{"status" => "bad"})) == ["bad"]
      assert titles(list(s, %{"status" => "good"}, reviewer: "ben")) == ["note only"]
    end

    test "each row carries the reviewer's verdict; nil reviewer sees none", %{source: s} do
      t = trace(s, %{title: "t"})
      {:ok, _} = Reviews.save_annotation(t, "ana", %{verdict: :bad})

      assert [%{verdict: :bad}] = list(s)
      assert [%{verdict: nil}] = list(s, %{}, reviewer: "ben")
      assert [%{verdict: nil}] = list(s, %{}, reviewer: nil)
    end

    test "project", %{source: s} do
      trace(s, %{title: "a", project: "shop"})
      trace(s, %{title: "b", project: "flags"})
      assert titles(list(s, %{"project" => "shop"})) == ["a"]
    end

    test "last 7 and 30 days", %{source: s} do
      trace(s, %{title: "2d", started_at: days_ago(2)})
      trace(s, %{title: "10d", started_at: days_ago(10)})
      trace(s, %{title: "40d", started_at: days_ago(40)})

      assert titles(list(s, %{"dates" => "7d"})) == ["2d"]
      assert titles(list(s, %{"dates" => "30d"})) == ["2d", "10d"]
    end

    test "custom date range includes both end days", %{source: s} do
      trace(s, %{title: "nov 10", started_at: ~U[2026-11-10 12:00:00Z]})
      trace(s, %{title: "nov 20", started_at: ~U[2026-11-20 12:00:00Z]})
      trace(s, %{title: "nov 25", started_at: ~U[2026-11-25 12:00:00Z]})

      params = %{"dates" => "custom", "from" => "2026-11-10", "to" => "2026-11-20"}
      assert titles(list(s, params)) == ["nov 20", "nov 10"]

      assert titles(list(s, %{"dates" => "custom", "from" => "2026-11-15"})) == [
               "nov 25",
               "nov 20"
             ]
    end

    test "flags: a trace must have every chosen flag", %{source: s} do
      trace(s, %{title: "both", flags: [:correction, :tool_error], started_at: days_ago(1)})
      trace(s, %{title: "correction", flags: [:correction], started_at: days_ago(2)})
      trace(s, %{title: "none", started_at: days_ago(3)})

      assert titles(list(s, %{"flags" => "correction"})) == ["both", "correction"]
      assert titles(list(s, %{"flags" => "correction,tool_error"})) == ["both"]
    end

    test "failure mode: the reviewer's annotation has it; none means bad with no mode", %{
      source: s
    } do
      tagged = trace(s, %{title: "tagged", started_at: days_ago(1)})
      untagged = trace(s, %{title: "untagged", started_at: days_ago(2)})
      good = trace(s, %{title: "good", started_at: days_ago(3)})
      {:ok, mode} = Reviews.create_failure_mode(%{name: "slow"})
      {:ok, a} = Reviews.save_annotation(tagged, "ana", %{verdict: :bad})
      {:ok, _} = Reviews.set_failure_modes(a, [mode.id])
      {:ok, _} = Reviews.save_annotation(untagged, "ana", %{verdict: :bad})
      {:ok, _} = Reviews.save_annotation(good, "ana", %{verdict: :good})

      assert titles(list(s, %{"mode" => to_string(mode.id)})) == ["tagged"]
      assert titles(list(s, %{"mode" => to_string(mode.id)}, reviewer: "ben")) == []
      assert titles(list(s, %{"mode" => "none"})) == ["untagged"]
    end

    test "queue: only traces in it", %{source: s} do
      inside = trace(s, %{title: "inside", started_at: days_ago(1)})
      trace(s, %{title: "outside", started_at: days_ago(2)})
      {:ok, queue} = Reviews.create_queue(%{name: "Q"})
      {:ok, 1} = Reviews.add_traces_to_queue(queue, [inside.id])

      assert titles(list(s, %{"queue" => to_string(queue.id)})) == ["inside"]
    end

    test "whose (the reviewer's) and model", %{source: s} do
      mine = trace(s, %{title: "mine", model: "opus", started_at: days_ago(1)})
      theirs = trace(s, %{title: "theirs", model: "sonnet", started_at: days_ago(2)})
      {:ok, _} = Reviews.save_annotation(mine, "ana", %{verdict: :bad, whose: :claude_work})
      {:ok, _} = Reviews.save_annotation(theirs, "ana", %{verdict: :bad, whose: :not_claude})

      assert titles(list(s, %{"whose" => "claude_work"})) == ["mine"]
      assert titles(list(s, %{"whose" => "claude_work"}, reviewer: "ben")) == []
      assert titles(list(s, %{"model" => "sonnet"})) == ["theirs"]
    end

    test "condition (from the run's metadata)", %{source: s} do
      trace(s, %{title: "with", metadata: %{"condition" => "with skill"}, started_at: days_ago(1)})

      trace(s, %{title: "without", metadata: %{"condition" => "without"}, started_at: days_ago(2)})

      trace(s, %{title: "none", started_at: days_ago(3)})

      assert titles(list(s, %{"condition" => "with skill"})) == ["with"]
      assert titles(list(s, %{"condition" => "without"})) == ["without"]
      assert Traces.list_conditions(s.id) == ["with skill", "without"]
    end
  end

  describe "filter_query/3" do
    test "works without a source", %{source: s, other: o} do
      a = trace(s, %{title: "a", project: "p"})
      b = trace(o, %{title: "b", project: "p"})
      trace(o, %{title: "c", project: "q"})

      ids =
        %Filters{project: "p"}
        |> Traces.filter_query("ana", now: @now)
        |> select([t], t.id)
        |> Repo.all()

      assert Enum.sort(ids) == Enum.sort([a.id, b.id])
    end
  end

  describe "list_traces/3 search" do
    test "matches titles, notes and event content", %{source: s} do
      by_title = trace(s, %{title: "Add migration for flags", started_at: days_ago(1)})
      by_note = trace(s, %{title: "Something else", started_at: days_ago(2)})
      by_event = trace(s, %{title: "Third", started_at: days_ago(3)})
      trace(s, %{title: "Unrelated", started_at: days_ago(4)})

      {:ok, _} = Reviews.save_annotation(by_note, "ben", %{note: "the migrations were skipped"})

      {:ok, _} =
        Traces.replace_events(by_event, [
          %{seq: 0, kind: :tool_result, content: "Running migrations now"}
        ])

      # Stemmed: "migration" matches "migrations".
      assert titles(list(s, %{"q" => "migration"})) == [
               by_title.title,
               by_note.title,
               by_event.title
             ]
    end

    test "supports quoted phrases and -exclusion", %{source: s} do
      trace(s, %{title: "fix the counter test", started_at: days_ago(1)})
      trace(s, %{title: "test the counter fix", started_at: days_ago(2)})

      assert titles(list(s, %{"q" => ~s("counter test")})) == ["fix the counter test"]
      assert titles(list(s, %{"q" => "counter -fix"})) == []
    end

    test "finds identifiers and paths inside text", %{source: s} do
      t = trace(s, %{title: "Fix the page", started_at: days_ago(1)})
      trace(s, %{title: "Unrelated", started_at: days_ago(2)})

      {:ok, _} =
        Traces.replace_events(t, [
          %{seq: 0, kind: :tool_call, content: "Edit lib/app_web/live/home_live.ex"}
        ])

      assert titles(list(s, %{"q" => "home_live"})) == ["Fix the page"]
      assert titles(list(s, %{"q" => "live/home_live.ex"})) == ["Fix the page"]
      # % and _ are literal, not wildcards.
      assert titles(list(s, %{"q" => "home%live"})) == []
    end

    test "very long event content is searchable at the start and doesn't break saving",
         %{source: s} do
      t = trace(s, %{title: "big"})
      content = "needle " <> String.duplicate("filler words here ", 200_000)

      assert {:ok, 1} =
               Traces.replace_events(t, [%{seq: 0, kind: :tool_result, content: content}])

      assert titles(list(s, %{"q" => "needle"})) == ["big"]
    end
  end

  describe "list_traces/3 sorting and keyset pages" do
    test "sorts; missing values come last", %{source: s} do
      trace(s, %{
        title: "old cheap short",
        started_at: days_ago(3),
        cost_usd: "0.10",
        duration_ms: 1_000
      })

      trace(s, %{
        title: "new pricey long",
        started_at: days_ago(1),
        cost_usd: "2.00",
        duration_ms: 9_000
      })

      trace(s, %{title: "mid", started_at: days_ago(2), cost_usd: nil, duration_ms: nil})
      trace(s, %{title: "no start", started_at: nil, cost_usd: "1.00", duration_ms: 5_000})

      assert titles(list(s)) == ["new pricey long", "mid", "old cheap short", "no start"]

      assert titles(list(s, %{"sort" => "oldest"})) == [
               "old cheap short",
               "mid",
               "new pricey long",
               "no start"
             ]

      assert titles(list(s, %{"sort" => "costliest"})) == [
               "new pricey long",
               "no start",
               "old cheap short",
               "mid"
             ]

      assert titles(list(s, %{"sort" => "longest"})) == [
               "new pricey long",
               "no start",
               "old cheap short",
               "mid"
             ]
    end

    for sort <- ~w(newest oldest longest costliest) do
      test "pages of 2 return every trace exactly once, in order (#{sort})", %{source: s} do
        # Ties and nulls on purpose: the keyset must break ties by id.
        for i <- 1..7 do
          trace(s, %{
            title: "t#{i}",
            started_at: if(i == 7, do: nil, else: days_ago(rem(i, 3))),
            cost_usd: if(i in [2, 5], do: nil, else: "#{rem(i, 2)}.50"),
            duration_ms: if(i == 3, do: nil, else: rem(i, 2) * 1000)
          })
        end

        filters = Filters.parse(%{"source" => to_string(s.id), "sort" => unquote(sort)})
        {all, nil} = Traces.list_traces(filters, "ana", limit: 100)

        paged =
          Stream.unfold(:start, fn
            nil ->
              nil

            cursor ->
              {rows, next} =
                Traces.list_traces(filters, "ana",
                  limit: 2,
                  cursor: if(cursor == :start, do: nil, else: cursor)
                )

              {rows, next}
          end)
          |> Enum.to_list()
          |> List.flatten()

        assert length(all) == 7
        assert Enum.map(paged, & &1.id) == Enum.map(all, & &1.id)
      end
    end

    test "the cursor is nil on the last page", %{source: s} do
      for i <- 1..3, do: trace(s, %{title: "t#{i}"})
      filters = Filters.parse(%{"source" => to_string(s.id)})

      assert {[_, _], cursor} = Traces.list_traces(filters, "ana", limit: 2)
      assert cursor
      assert {[_], nil} = Traces.list_traces(filters, "ana", limit: 2, cursor: cursor)
    end
  end

  describe "trace_stats/3" do
    test "counts total, annotated, good and bad under the same filters", %{source: s} do
      traces =
        for i <- 1..6, do: trace(s, %{title: "t#{i}", project: if(i <= 5, do: "shop", else: "x")})

      verdicts = [:good, :good, :bad, :skip]

      for {t, v} <- Enum.zip(traces, verdicts),
          do: {:ok, _} = Reviews.save_annotation(t, "ana", %{verdict: v})

      {:ok, _} = Reviews.save_annotation(Enum.at(traces, 4), "ben", %{verdict: :bad})

      filters = Filters.parse(%{"source" => to_string(s.id), "project" => "shop"})

      assert Traces.trace_stats(filters, "ana", now: @now) == %{
               total: 5,
               annotated: 4,
               good: 2,
               bad: 1
             }

      assert Traces.trace_stats(filters, nil, now: @now) == %{
               total: 5,
               annotated: 0,
               good: 0,
               bad: 0
             }
    end
  end

  describe "list_trace_ids/2" do
    test "every id matching the filters, across all pages", %{source: s, other: o} do
      ids =
        for i <- 1..60,
            do: trace(s, %{title: "t#{i}", project: if(i <= 55, do: "shop", else: "x")}).id

      trace(o, %{title: "other", project: "shop"})

      filters = Filters.parse(%{"source" => to_string(s.id), "project" => "shop"})
      assert Enum.sort(Traces.list_trace_ids(filters, "ana")) == Enum.sort(Enum.take(ids, 55))
    end

    test "in the same order as the list", %{source: s} do
      for i <- 1..5,
          do: trace(s, %{title: "t#{i}", started_at: days_ago(i), cost_usd: "#{rem(i, 3)}.00"})

      for sort <- ~w(newest oldest costliest) do
        filters = Filters.parse(%{"source" => to_string(s.id), "sort" => sort})
        {rows, nil} = Traces.list_traces(filters, "ana", limit: 100)
        assert Traces.list_trace_ids(filters, "ana") == Enum.map(rows, & &1.id), sort
      end
    end

    test "uses the reviewer for status filters", %{source: s} do
      t = trace(s, %{title: "rated"})
      trace(s, %{title: "not rated"})
      {:ok, _} = Reviews.save_annotation(t, "ana", %{verdict: :bad})

      filters = Filters.parse(%{"source" => to_string(s.id), "status" => "bad"})
      assert Traces.list_trace_ids(filters, "ana") == [t.id]
      assert Traces.list_trace_ids(filters, "ben") == []
    end
  end

  describe "list_projects/1" do
    test "distinct projects of one source, sorted, no blanks", %{source: s, other: o} do
      trace(s, %{project: "shop"})
      trace(s, %{project: "flags"})
      trace(s, %{project: "shop"})
      trace(s, %{project: nil})
      trace(o, %{project: "elsewhere"})

      assert Traces.list_projects(s.id) == ["flags", "shop"]
    end
  end
end
