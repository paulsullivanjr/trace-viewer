defmodule TraceViewer.Traces.Filters do
  @moduledoc """
  The Traces page filters, parsed from URL params. Unknown or invalid values are
  dropped, so a hand-edited URL never breaks the page. `source` is required before
  anything is listed.
  """

  defstruct source: nil,
            status: nil,
            project: nil,
            dates: nil,
            from: nil,
            to: nil,
            flags: [],
            sort: :newest,
            q: nil,
            mode: nil,
            queue: nil,
            whose: nil,
            model: nil,
            condition: nil

  @statuses %{
    "annotated" => :annotated,
    "unannotated" => :unannotated,
    "good" => :good,
    "bad" => :bad
  }
  @dates %{"7d" => :d7, "30d" => :d30, "custom" => :custom}
  @sorts %{
    "newest" => :newest,
    "oldest" => :oldest,
    "longest" => :longest,
    "costliest" => :costliest
  }
  @flags %{
    "correction" => :correction,
    "tool_error" => :tool_error,
    "blocked" => :blocked,
    "truncated" => :truncated,
    "hit_step_limit" => :hit_step_limit
  }

  @whose Map.new(
           ~w(claude_work claude_review_missed not_claude model harness task)a,
           &{Atom.to_string(&1), &1}
         )

  def flags, do: Map.values(@flags)

  def parse(params) do
    dates = @dates[params["dates"]]

    %__MODULE__{
      source: integer(params["source"]),
      status: @statuses[params["status"]],
      project: text(params["project"]),
      dates: dates,
      from: (dates == :custom && date(params["from"])) || nil,
      to: (dates == :custom && date(params["to"])) || nil,
      flags:
        (params["flags"] || "")
        |> String.split(",")
        |> Enum.map(&@flags[&1])
        |> Enum.reject(&is_nil/1),
      sort: @sorts[params["sort"]] || :newest,
      q: text(params["q"]),
      mode: if(params["mode"] == "none", do: :none, else: integer(params["mode"])),
      queue: integer(params["queue"]),
      whose: @whose[params["whose"]],
      model: text(params["model"]),
      condition: text(params["condition"])
    }
  end

  @doc "Back to URL params, leaving out empty values and the default sort."
  def to_params(%__MODULE__{} = f) do
    %{
      "source" => f.source && to_string(f.source),
      "status" => key(@statuses, f.status),
      "project" => f.project,
      "dates" => key(@dates, f.dates),
      "from" => f.from && Date.to_iso8601(f.from),
      "to" => f.to && Date.to_iso8601(f.to),
      "flags" => if(f.flags != [], do: Enum.map_join(f.flags, ",", &key(@flags, &1))),
      "sort" => if(f.sort != :newest, do: key(@sorts, f.sort)),
      "q" => f.q,
      "mode" => f.mode && to_string(f.mode),
      "queue" => f.queue && to_string(f.queue),
      "whose" => f.whose && Atom.to_string(f.whose),
      "model" => f.model,
      "condition" => f.condition
    }
    |> Map.reject(fn {_k, v} -> is_nil(v) end)
  end

  defp key(map, value), do: Enum.find_value(map, fn {k, v} -> v == value && k end)

  defp integer(value) when is_binary(value) do
    case Integer.parse(value) do
      {n, ""} when n > 0 -> n
      _ -> nil
    end
  end

  defp integer(_), do: nil

  defp date(value) when is_binary(value) do
    case Date.from_iso8601(value) do
      {:ok, date} -> date
      _ -> nil
    end
  end

  defp date(_), do: nil

  defp text(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp text(_), do: nil
end
