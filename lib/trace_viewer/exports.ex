defmodule TraceViewer.Exports do
  @moduledoc """
  Downloads built from the Traces page's filters: annotations as CSV, failure-mode
  counts as CSV, and traces as JSONL (for eval sets).

  CSVs are UTF-8 with a BOM and quote every field, so commas, quotes and line breaks
  stay in one cell in Excel, Numbers and Sheets.
  """
  import Ecto.Query

  alias TraceViewer.{Analysis, Repo, Traces}
  alias TraceViewer.Reviews.{Annotation, FailureMode, Queue, QueueItem}
  alias TraceViewer.Traces.{Event, Filters}

  @bom "﻿"
  @output_chars 500
  @excerpt_chars 100

  @annotation_columns [
    :trace_id,
    :input,
    :context,
    :output,
    :pass_fail,
    :open_code,
    :axial_code,
    :ideal_output,
    :judge_label,
    :judge_critique,
    :whose,
    :first_problem,
    :flags,
    :outcome,
    :queues
  ]

  def annotation_columns, do: @annotation_columns

  ## CSV

  @doc "A CSV document: BOM, header row, every field quoted, CRLF line ends."
  def csv(header, rows) do
    lines = Enum.map([header | rows], fn row -> Enum.map_join(row, ",", &field/1) <> "\r\n" end)
    IO.iodata_to_binary([@bom | lines])
  end

  defp field(nil), do: ~s("")
  defp field(value), do: ~s(") <> String.replace(to_string(value), ~s("), ~s("")) <> ~s(")

  ## Annotations

  @doc "The annotations CSV: one row per trace the reviewer annotated under the filters."
  def annotations_csv(%Filters{} = filters, reviewer) do
    rows =
      for record <- annotation_records(filters, reviewer) do
        Enum.map(@annotation_columns, &cell(Map.fetch!(record, &1)))
      end

    csv(Enum.map(@annotation_columns, &Atom.to_string/1), rows)
  end

  defp cell(list) when is_list(list), do: Enum.join(list, "; ")
  defp cell(value), do: value

  @doc "One record (a map with the annotation columns) per annotated trace under the filters."
  def annotation_records(%Filters{} = filters, reviewer) do
    records(filters, reviewer, annotated_only: true)
  end

  ## Failure modes

  @doc """
  `axial_code, count, share_of_fails`: modes counted on fail traces only, the same
  numbers as the Failure modes page, then a `(no mode)` row for fails with no mode.
  """
  def failure_modes_csv(%Filters{} = filters, reviewer) do
    summary = filters |> Analysis.rows(reviewer) |> Analysis.summary()
    names = Repo.all(from m in FailureMode, select: {m.id, m.name}) |> Map.new()

    rows =
      Enum.map(summary.modes, &[names[&1.mode_id], &1.count, share(&1.count, summary.bad)]) ++
        [["(no mode)", summary.no_mode, share(summary.no_mode, summary.bad)]]

    csv(["axial_code", "count", "share_of_fails"], rows)
  end

  defp share(_count, 0), do: 0
  defp share(count, bad), do: Float.round(count / bad, 4)

  ## JSONL

  @doc """
  Every trace under the filters, one JSON object per line: the annotation columns
  (lists as arrays; review fields null when unannotated) plus source, project, model
  and started_at. Option `messages: true` adds each trace's events as `messages`.
  """
  def traces_jsonl(%Filters{} = filters, reviewer, opts \\ []) do
    records = records(filters, reviewer, annotated_only: false)
    messages = if opts[:messages], do: messages_by_trace(Enum.map(records, & &1.trace_id))

    Enum.map_join(records, fn record ->
      record =
        if messages, do: Map.put(record, :messages, messages[record.trace_id] || []), else: record

      Jason.encode!(record) <> "\n"
    end)
  end

  defp messages_by_trace(trace_ids) do
    Repo.all(
      from e in Event,
        left_join: p in Event,
        on: p.id == e.parent_event_id,
        where: e.trace_id in ^trace_ids,
        order_by: [e.trace_id, e.seq],
        select:
          {e.trace_id,
           %{
             seq: e.seq,
             parent_seq: p.seq,
             kind: e.kind,
             name: e.name,
             call_id: e.call_id,
             content: e.content,
             is_error: e.is_error,
             timestamp: e.timestamp
           }}
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  ## Building records

  defp records(filters, reviewer, opts) do
    query =
      filters
      |> Traces.filter_query(reviewer)
      |> join(:inner, [t], s in assoc(t, :source), as: :source)
      |> order_by([t], desc_nulls_last: t.started_at, desc: t.id)
      |> select([t, annotation: a, source: s], {t, s.name, a.id})

    query =
      if opts[:annotated_only],
        do: where(query, [annotation: a], not is_nil(a.verdict)),
        else: query

    rows = Repo.all(query)
    trace_ids = Enum.map(rows, fn {t, _, _} -> t.id end)

    annotations =
      rows
      |> Enum.map(fn {_, _, id} -> id end)
      |> Enum.reject(&is_nil/1)
      |> load_annotations()

    queues = queue_names(trace_ids)
    finals = final_messages(trace_ids)

    for {trace, source_name, annotation_id} <- rows do
      record(trace, source_name, annotations[annotation_id], queues, finals)
    end
  end

  defp record(trace, source_name, annotation, queues, finals) do
    a = annotation || %{}

    %{
      trace_id: trace.id,
      input: trace.title,
      context: context(trace, source_name),
      output: output(trace, finals[trace.id]),
      pass_fail: pass_fail(a[:verdict]),
      open_code: a[:note],
      axial_code: a[:modes] || [],
      ideal_output: a[:ideal_output],
      judge_label: nil,
      judge_critique: nil,
      whose: a[:whose] && Atom.to_string(a[:whose]),
      first_problem: first_problem(a[:first_problem]),
      flags: Enum.map(trace.flags, &Atom.to_string/1),
      outcome: trace.outcome,
      queues: Map.get(queues, trace.id, []),
      source: source_name,
      project: trace.project,
      model: trace.model,
      started_at: trace.started_at
    }
  end

  defp load_annotations([]), do: %{}

  defp load_annotations(ids) do
    live_modes = from m in FailureMode, where: is_nil(m.merged_into_id), order_by: m.name

    from(a in Annotation, where: a.id in ^ids)
    |> Repo.all()
    |> Repo.preload([:first_problem_event, failure_modes: live_modes])
    |> Map.new(fn a ->
      {a.id,
       %{
         verdict: a.verdict,
         note: a.note,
         ideal_output: a.ideal_output,
         whose: a.whose,
         modes: Enum.map(a.failure_modes, & &1.name),
         first_problem: a.first_problem_event
       }}
    end)
  end

  defp queue_names(trace_ids) do
    Repo.all(
      from i in QueueItem,
        join: q in Queue,
        on: q.id == i.queue_id,
        where: i.trace_id in ^trace_ids,
        order_by: [q.name, q.id],
        select: {i.trace_id, q.name}
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  # The last top-level assistant message with text, per trace. Tool calls are their
  # own events, so assistant events always hold text; blank ones are skipped anyway.
  defp final_messages(trace_ids) do
    Repo.all(
      from e in Event,
        where: e.trace_id in ^trace_ids and e.kind == :assistant and is_nil(e.parent_event_id),
        where: fragment("btrim(coalesce(?, '')) <> ''", e.content),
        distinct: e.trace_id,
        order_by: [e.trace_id, desc: e.seq],
        select: {e.trace_id, e.content}
    )
    |> Map.new()
  end

  defp context(trace, source_name) do
    m = trace.metadata || %{}

    [
      source_name,
      trace.project,
      m["condition"] && "condition: #{m["condition"]}",
      m["repeat"] && "repeat #{m["repeat"]}"
    ]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(" · ")
  end

  defp output(trace, last_assistant) do
    m = trace.metadata || %{}
    final = (m["final"] || last_assistant || "") |> String.slice(0, @output_chars)

    case m["checks"] do
      checks when is_map(checks) and map_size(checks) > 0 ->
        list = checks |> Enum.sort() |> Enum.map_join(", ", fn {k, v} -> "#{k}=#{v}" end)
        Enum.join(Enum.reject([final, "checks: #{list}"], &(&1 == "")), " · ")

      _ ->
        final
    end
  end

  defp pass_fail(:good), do: "pass"
  defp pass_fail(:bad), do: "fail"
  defp pass_fail(:skip), do: "skip"
  defp pass_fail(nil), do: nil

  defp first_problem(nil), do: nil

  defp first_problem(%Event{seq: seq, content: content}) do
    line =
      (content || "")
      |> String.split("\n")
      |> Enum.map(&String.trim/1)
      |> Enum.find("", &(&1 != ""))
      |> String.slice(0, @excerpt_chars)

    String.trim("step #{seq + 1}: #{line}")
  end
end
