defmodule TraceViewer.Reviews.QueueItem do
  @moduledoc "A trace's place in a queue."
  use Ecto.Schema

  schema "queue_items" do
    field :position, :integer

    belongs_to :queue, TraceViewer.Reviews.Queue
    belongs_to :trace, TraceViewer.Traces.Trace
  end
end
