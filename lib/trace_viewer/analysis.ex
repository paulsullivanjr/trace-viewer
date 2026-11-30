defmodule TraceViewer.Analysis do
  @moduledoc """
  Failure-mode counts for the Failure modes page.

  `rows/2` loads one small map per trace the reviewer rated good or bad in scope;
  the other functions count those rows and touch no database, so they can be checked
  by hand. Modes are counted on bad traces only, and "share" is the share of bad traces.
  """
  import Ecto.Query

  alias TraceViewer.{Repo, Stats, Traces}
  alias TraceViewer.Reviews.FailureMode
  alias TraceViewer.Traces.Filters

  ## Loading

  @doc """
  One map per trace the reviewer rated good or bad under the filters (the same filter
  code as the Traces page, so counts and click-through agree):
  `%{trace_id, verdict, whose, project, source_id, model, week, mode_ids}`.
  `mode_ids` holds only modes that haven't been merged away.
  """
  def rows(%Filters{} = filters, reviewer, opts \\ []) do
    rows =
      filters
      |> Traces.filter_query(reviewer, opts)
      |> where([annotation: a], a.verdict in [:good, :bad])
      |> select([t, annotation: a], %{
        annotation_id: a.id,
        trace_id: t.id,
        verdict: a.verdict,
        whose: a.whose,
        project: t.project,
        source_id: t.source_id,
        model: t.model,
        started_at: t.started_at
      })
      |> Repo.all()

    modes = mode_ids_by_annotation(Enum.map(rows, & &1.annotation_id))

    for row <- rows do
      row
      |> Map.drop([:annotation_id, :started_at])
      |> Map.merge(%{
        week: week_of(row.started_at),
        mode_ids: modes |> Map.get(row.annotation_id, []) |> Enum.sort()
      })
    end
  end

  defp mode_ids_by_annotation([]), do: %{}

  defp mode_ids_by_annotation(annotation_ids) do
    Repo.all(
      from am in "annotation_failure_modes",
        join: m in FailureMode,
        on: m.id == am.failure_mode_id and is_nil(m.merged_into_id),
        where: am.annotation_id in ^annotation_ids,
        select: {am.annotation_id, am.failure_mode_id}
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  ## Counting

  @doc """
  `%{rated, bad, bad_rate, interval, modes: [%{mode_id, count, share}], no_mode}`.
  `rated` is good + bad (skips are never rows); `interval` is the 95% Wilson interval
  of the bad rate. Modes come most first, ties by id.
  """
  def summary(rows) do
    bad_rows = Enum.filter(rows, &(&1.verdict == :bad))
    rated = length(rows)
    bad = length(bad_rows)

    modes =
      for {mode_id, count} <- mode_counts(bad_rows) |> sort_counts() do
        %{mode_id: mode_id, count: count, share: count / bad}
      end

    %{
      rated: rated,
      bad: bad,
      bad_rate: if(rated > 0, do: bad / rated),
      interval: Stats.wilson(bad, rated),
      modes: modes,
      no_mode: Enum.count(bad_rows, &(&1.mode_ids == []))
    }
  end

  @doc """
  Rows grouped by `:whose`, `:project`, `:source`, `:model` or `:week`:
  `[%{key, rated, bad, modes: %{mode_id => count}}]`. Most bad first (ties: most
  rated, then key); weeks newest first. A missing value (`nil` key) comes last.
  """
  def breakdown(rows, dimension) do
    field = if dimension == :source, do: :source_id, else: dimension

    groups =
      for {key, group} <- Enum.group_by(rows, &Map.fetch!(&1, field)) do
        bad_rows = Enum.filter(group, &(&1.verdict == :bad))
        %{key: key, rated: length(group), bad: length(bad_rows), modes: mode_counts(bad_rows)}
      end

    {missing, present} = Enum.split_with(groups, &is_nil(&1.key))
    sort_groups(present, dimension) ++ missing
  end

  defp sort_groups(groups, :week), do: Enum.sort_by(groups, & &1.key, {:desc, Date})
  defp sort_groups(groups, _), do: Enum.sort_by(groups, &{-&1.bad, -&1.rated, &1.key})

  @doc """
  The last `weeks` weeks (consecutive, ending at the latest week in the rows) and the
  `top_n` modes with the most bad traces in them:
  `%{weeks: [monday], rated: [n], bad: [n], modes: [%{mode_id, counts: [n]}]}`.
  Modes with nothing in the window are left out.
  """
  def weekly_trend(rows, top_n, weeks) do
    dated = Enum.reject(rows, &is_nil(&1.week))

    case Enum.max_by(dated, & &1.week, Date, fn -> nil end) do
      nil ->
        %{weeks: [], rated: [], bad: [], modes: []}

      %{week: latest} ->
        mondays = for i <- (weeks - 1)..0//-1, do: Date.add(latest, -7 * i)
        by_week = Enum.group_by(dated, & &1.week)
        in_window = Enum.flat_map(mondays, &Map.get(by_week, &1, []))

        bad_by_week =
          Map.new(by_week, fn {w, rs} -> {w, Enum.filter(rs, &(&1.verdict == :bad))} end)

        top =
          in_window
          |> Enum.filter(&(&1.verdict == :bad))
          |> mode_counts()
          |> sort_counts()
          |> Enum.take(top_n)

        %{
          weeks: mondays,
          rated: Enum.map(mondays, &length(Map.get(by_week, &1, []))),
          bad: Enum.map(mondays, &length(Map.get(bad_by_week, &1, []))),
          modes:
            for {mode_id, _total} <- top do
              counts =
                for w <- mondays,
                    do: Enum.count(Map.get(bad_by_week, w, []), &(mode_id in &1.mode_ids))

              %{mode_id: mode_id, counts: counts}
            end
        }
    end
  end

  @doc "The Monday of the local-time week a time falls in; nil for nil."
  def week_of(nil), do: nil

  def week_of(%DateTime{} = dt) do
    {date, _time} =
      dt
      |> DateTime.to_naive()
      |> NaiveDateTime.to_erl()
      |> :calendar.universal_time_to_local_time()

    date |> Date.from_erl!() |> Date.beginning_of_week()
  end

  defp mode_counts(rows), do: rows |> Enum.flat_map(& &1.mode_ids) |> Enum.frequencies()

  defp sort_counts(counts), do: Enum.sort_by(counts, fn {id, n} -> {-n, id} end)
end
