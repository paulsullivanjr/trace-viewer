defmodule TraceViewer.Stats do
  @moduledoc "Small statistics helpers."

  @z 1.96

  @doc """
  95% Wilson score interval for `successes` out of `n`, as `{low, high}` between 0 and 1.
  Returns nil when `n` is 0.
  """
  def wilson(_successes, 0), do: nil

  def wilson(successes, n) do
    p = successes / n
    z2 = @z * @z
    denominator = 1 + z2 / n
    centre = (p + z2 / (2 * n)) / denominator
    margin = @z * :math.sqrt(p * (1 - p) / n + z2 / (4 * n * n)) / denominator
    {max(0.0, centre - margin), min(1.0, centre + margin)}
  end
end
