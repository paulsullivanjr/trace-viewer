defmodule TraceViewer.Categoriser.Manual do
  @moduledoc """
  Categoriser backend that calls nothing. The Queues page shows the prompt for you to
  paste into Claude yourself, and you paste the JSON answer back
  (`TraceViewer.Categoriser.save_answer/2`).
  """
  @behaviour TraceViewer.Categoriser

  @impl true
  def model, do: "manual"

  @impl true
  def ask(_prompt), do: :manual
end
