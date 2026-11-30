defmodule TraceViewer.Labels do
  @moduledoc """
  Hand-checks the importer's calls on user-role messages: was it typed by you or
  injected by Claude Code (`system`), and is it a possible correction?

  `sample_events/1` picks a seeded sample for you to label in a CSV, and `score/1`
  compares your labels with the parser's. For kind, `system` is the positive class;
  for correction, "is a correction" is.
  """
  import Ecto.Query

  alias TraceViewer.Repo
  alias TraceViewer.Traces.Event

  @columns ~w(event_id text parser_kind parser_correction my_kind my_correction)
  @text_limit 300

  ## Sampling

  @doc """
  Picks `:n` (default 60) top-level user-role events: half the parser called `system`,
  half `human` (all of a kind if there are fewer). Nested events (subagent briefs)
  are left out. The same `:seed` (default 1) and database give the same sample.
  """
  def sample_events(opts \\ []) do
    n = Keyword.get(opts, :n, 60)
    seed = Keyword.get(opts, :seed, 1)

    pool =
      Repo.all(
        from e in Event,
          where: e.kind in [:user, :system] and is_nil(e.parent_event_id),
          order_by: e.id,
          select: %{id: e.id, kind: e.kind, content: e.content, is_correction: e.is_correction}
      )

    {system, human} = Enum.split_with(pool, &(&1.kind == :system))

    :rand.seed(:exsss, {seed, seed, seed})

    picked =
      Enum.take(Enum.shuffle(system), div(n, 2)) ++ Enum.take(Enum.shuffle(human), n - div(n, 2))

    # Mixed together, so you don't label all the system rows in one block.
    for e <- Enum.shuffle(picked) do
      %{
        event_id: e.id,
        text: String.slice(e.content || "", 0, @text_limit),
        parser_kind: if(e.kind == :system, do: :system, else: :human),
        parser_correction: e.is_correction
      }
    end
  end

  @doc "The sample as CSV, with `my_kind` and `my_correction` left empty."
  def sample_csv(sample) do
    rows =
      for s <- sample do
        [
          to_string(s.event_id),
          s.text,
          to_string(s.parser_kind),
          to_string(s.parser_correction),
          "",
          ""
        ]
      end

    encode_csv([@columns | rows])
  end

  ## Reading labels

  @doc "Reads a labelled CSV. Columns may be in any order; blank labels become nil."
  def parse_labels(csv) do
    [header | rows] = decode_csv(csv)

    case @columns -- header do
      [] ->
        rows
        |> Enum.with_index(2)
        |> Enum.reduce_while({:ok, []}, fn {values, line}, {:ok, acc} ->
          case parse_row(Map.new(Enum.zip(header, values)), line) do
            {:ok, row} -> {:cont, {:ok, [row | acc]}}
            error -> {:halt, error}
          end
        end)
        |> then(fn
          {:ok, acc} -> {:ok, Enum.reverse(acc)}
          error -> error
        end)

      missing ->
        {:error, "missing column(s): #{Enum.join(missing, ", ")}"}
    end
  end

  defp parse_row(fields, line) do
    id = fields["event_id"]

    with {:ok, parser_kind} <- label(:kind, fields, "parser_kind", line, id),
         {:ok, parser_correction} <- label(:bool, fields, "parser_correction", line, id),
         {:ok, my_kind} <- label(:kind, fields, "my_kind", line, id),
         {:ok, my_correction} <- label(:bool, fields, "my_correction", line, id) do
      {:ok,
       %{
         event_id: String.to_integer(id),
         text: fields["text"],
         parser_kind: parser_kind,
         parser_correction: parser_correction,
         my_kind: my_kind,
         my_correction: my_correction
       }}
    end
  end

  defp label(type, fields, column, line, id) do
    value = (fields[column] || "") |> String.trim() |> String.downcase()

    case {type, value} do
      {_, ""} ->
        {:ok, nil}

      {:kind, v} when v in ~w(system s) ->
        {:ok, :system}

      {:kind, v} when v in ~w(human h user) ->
        {:ok, :human}

      {:bool, v} when v in ~w(yes y true 1) ->
        {:ok, true}

      {:bool, v} when v in ~w(no n false 0) ->
        {:ok, false}

      _ ->
        {:error, ~s[line #{line} (event #{id}): #{column} "#{fields[column]}" is not understood]}
    end
  end

  ## Scoring

  @doc """
  Compares your labels with the parser's, for kind (positive = system) and for
  correction (positive = true) separately. Rows without your label are skipped.
  """
  def score(rows) do
    %{
      kind: confusion(rows, :parser_kind, :my_kind, :system),
      correction: confusion(rows, :parser_correction, :my_correction, true)
    }
  end

  defp confusion(rows, parser_key, my_key, positive) do
    labelled = Enum.reject(rows, &is_nil(Map.fetch!(&1, my_key)))

    count = fn parser?, mine? ->
      Enum.count(labelled, fn row ->
        Map.fetch!(row, parser_key) == positive == parser? and
          Map.fetch!(row, my_key) == positive == mine?
      end)
    end

    {tp, fp, tn, fn_} =
      {count.(true, true), count.(true, false), count.(false, false), count.(false, true)}

    %{
      tp: tp,
      fp: fp,
      tn: tn,
      fn: fn_,
      tpr: rate(tp, tp + fn_),
      tnr: rate(tn, tn + fp),
      labelled: length(labelled),
      unlabelled: length(rows) - length(labelled),
      disagreements:
        Enum.filter(labelled, &(Map.fetch!(&1, parser_key) != Map.fetch!(&1, my_key))),
      keys: {parser_key, my_key}
    }
  end

  defp rate(_n, 0), do: nil
  defp rate(n, total), do: n / total

  @doc "The scores as text, for the terminal."
  def format_report(%{kind: kind, correction: correction}) do
    [
      section("Kind (positive = system)", kind),
      section("Correction (positive = correction)", correction)
    ]
    |> Enum.join("\n\n")
  end

  defp section(title, s) do
    {parser_key, my_key} = s.keys

    disagreements =
      for row <- s.disagreements do
        text = row.text |> String.replace(~r/\s+/, " ") |> String.trim()

        "    event #{row.event_id}: parser #{show(Map.fetch!(row, parser_key))}, you #{show(Map.fetch!(row, my_key))}: #{text}"
      end

    Enum.join(
      [
        "#{title}: #{s.labelled} labelled, #{s.unlabelled} unlabelled",
        "  TP #{s.tp}  FP #{s.fp}  TN #{s.tn}  FN #{s.fn}",
        "  TPR #{percent(s.tpr)}  TNR #{percent(s.tnr)}",
        "  Disagreements (#{length(disagreements)}):"
        | if(disagreements == [], do: ["    none"], else: disagreements)
      ],
      "\n"
    )
  end

  defp show(true), do: "correction"
  defp show(false), do: "not correction"
  defp show(kind), do: to_string(kind)

  defp percent(nil), do: "n/a"
  defp percent(rate), do: "#{Float.round(rate * 100, 1)}%"

  ## CSV (small, RFC 4180; no CSV library in deps)

  @doc "Encodes rows (lists of strings) as CSV, quoting fields that need it."
  def encode_csv(rows) do
    Enum.map_join(rows, fn row -> Enum.map_join(row, ",", &field/1) <> "\n" end)
  end

  defp field(value) do
    if String.contains?(value, [",", "\"", "\n", "\r"]),
      do: ~s("#{String.replace(value, "\"", "\"\"")}"),
      else: value
  end

  @doc "Decodes CSV into rows. Handles quoted fields, CRLF, a BOM and blank lines."
  def decode_csv(binary) do
    binary |> String.trim_leading("﻿") |> parse([], [], [], false)
  end

  # parse(rest, rows, row, field, in_quotes?)
  defp parse(<<?", ?", rest::binary>>, rows, row, field, true),
    do: parse(rest, rows, row, [field, ?"], true)

  defp parse(<<?", rest::binary>>, rows, row, field, true),
    do: parse(rest, rows, row, field, false)

  defp parse(<<c, rest::binary>>, rows, row, field, true),
    do: parse(rest, rows, row, [field, c], true)

  defp parse(<<?", rest::binary>>, rows, row, field, false),
    do: parse(rest, rows, row, field, true)

  defp parse(<<?,, rest::binary>>, rows, row, field, false),
    do: parse(rest, rows, [done(field) | row], [], false)

  defp parse(<<?\r, ?\n, rest::binary>>, rows, row, field, false),
    do: parse(rest, end_row(rows, row, field), [], [], false)

  defp parse(<<?\n, rest::binary>>, rows, row, field, false),
    do: parse(rest, end_row(rows, row, field), [], [], false)

  defp parse(<<c, rest::binary>>, rows, row, field, false),
    do: parse(rest, rows, row, [field, c], false)

  defp parse(<<>>, rows, row, field, _), do: rows |> end_row(row, field) |> Enum.reverse()

  defp end_row(rows, [], []), do: rows
  defp end_row(rows, row, field), do: [Enum.reverse([done(field) | row]) | rows]

  defp done(field), do: IO.iodata_to_binary(field)
end
