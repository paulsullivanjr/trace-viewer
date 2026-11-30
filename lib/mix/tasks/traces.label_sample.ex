defmodule Mix.Tasks.Traces.LabelSample do
  @shortdoc "Writes a seeded sample of user-role events to a CSV for hand-labelling"

  @moduledoc """
  Picks user-role events from the imported traces, about half that the parser called
  `system` and half `human`, and writes them to a CSV for you to label.

      mix traces.label_sample [--out label_sample.csv] [--n 60] [--seed 1] [--force]

  Fill in `my_kind` (`system` / `human`) and `my_correction` (`yes` / `no`), then run
  `mix traces.score_labels label_sample.csv`. Subagent briefs are not sampled.

  The file holds real trace text and is gitignored. An existing file is never
  overwritten (it may hold your labels) unless `--force` is given.
  """
  use Mix.Task

  alias TraceViewer.Labels

  @impl Mix.Task
  def run(args) do
    {opts, _rest, invalid} =
      OptionParser.parse(args,
        strict: [out: :string, n: :integer, seed: :integer, force: :boolean]
      )

    if invalid != [], do: Mix.raise("Unknown options: #{inspect(invalid)}")

    path = opts[:out] || "label_sample.csv"
    n = opts[:n] || 60

    if File.exists?(path) and !opts[:force] do
      Mix.raise("#{path} already exists (it may hold your labels). Use --force to overwrite it.")
    end

    Mix.Task.run("app.start")
    sample = Labels.sample_events(n: n, seed: opts[:seed] || 1)
    File.write!(path, Labels.sample_csv(sample))

    system = Enum.count(sample, &(&1.parser_kind == :system))
    human = length(sample) - system

    Mix.shell().info(
      "Wrote #{length(sample)} events (#{system} system, #{human} human) to #{path}"
    )

    if length(sample) < n do
      Mix.shell().info(
        "Only #{system} system and #{human} human events were available for the #{n} asked for."
      )
    end
  end
end
