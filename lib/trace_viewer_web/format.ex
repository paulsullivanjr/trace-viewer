defmodule TraceViewerWeb.Format do
  @moduledoc """
  Display helpers shared by pages. Times are shown in the machine's local time;
  the year only when it isn't this year.
  """

  @months ~w(Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec)

  @doc ~s(e.g. "28 Nov 14:02")
  def local_time(nil), do: nil

  def local_time(%DateTime{} = dt) do
    {{_y, _m, _d}, {h, min, _s}} = local(dt)
    "#{local_date(dt)} #{pad(h)}:#{pad(min)}"
  end

  @doc ~s(e.g. "28 Nov")
  def local_date(nil), do: nil

  def local_date(%DateTime{} = dt) do
    {{y, m, d}, _time} = local(dt)
    year = if y != Date.utc_today().year, do: " #{y}", else: ""
    "#{d} #{Enum.at(@months, m - 1)}#{year}"
  end

  @doc ~s(e.g. "14:02")
  def local_clock(nil), do: nil

  def local_clock(%DateTime{} = dt) do
    {_date, {h, min, _s}} = local(dt)
    "#{pad(h)}:#{pad(min)}"
  end

  @doc ~s(e.g. "25,000")
  def number(n) when is_integer(n) do
    n
    |> Integer.to_string()
    |> String.reverse()
    |> String.replace(~r/(\d{3})(?=\d)/, "\\1,")
    |> String.reverse()
  end

  defp local(dt) do
    dt
    |> DateTime.to_naive()
    |> NaiveDateTime.to_erl()
    |> :calendar.universal_time_to_local_time()
  end

  defp pad(n), do: n |> Integer.to_string() |> String.pad_leading(2, "0")
end
