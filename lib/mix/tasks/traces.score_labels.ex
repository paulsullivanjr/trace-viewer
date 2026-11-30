defmodule Mix.Tasks.Traces.ScoreLabels do
  @shortdoc "Compares your labels in a label_sample CSV with the parser's"

  @moduledoc """
  Scores the parser against your labels, for kind (positive = system) and for
  correction (positive = correction) separately, and lists every disagreement.

      mix traces.score_labels label_sample.csv

  Rows you haven't labelled are skipped and counted.
  """
  use Mix.Task

  alias TraceViewer.Labels

  @impl Mix.Task
  def run([path]) do
    case path |> File.read!() |> Labels.parse_labels() do
      {:ok, rows} -> rows |> Labels.score() |> Labels.format_report() |> Mix.shell().info()
      {:error, message} -> Mix.raise("#{path}: #{message}")
    end
  end

  def run(_args), do: Mix.raise("Usage: mix traces.score_labels label_sample.csv")
end
