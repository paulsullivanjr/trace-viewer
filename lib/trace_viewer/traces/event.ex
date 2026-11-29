defmodule TraceViewer.Traces.Event do
  @moduledoc "One step in a trace. Subagent events nest under `parent_event_id`."
  use Ecto.Schema
  import Ecto.Changeset

  @kinds [:user, :assistant, :tool_call, :tool_result, :system, :subagent]

  schema "events" do
    field :seq, :integer
    field :kind, Ecto.Enum, values: @kinds
    field :name, :string
    field :call_id, :string
    field :content, :string
    field :is_error, :boolean, default: false
    # A message you typed that looks like a correction (review_sessions.py's word list).
    field :is_correction, :boolean, default: false
    field :tokens, :integer
    field :timestamp, :utc_datetime

    belongs_to :trace, TraceViewer.Traces.Trace
    belongs_to :parent_event, __MODULE__
  end

  @doc "`trace_id` and `parent_event_id` are set by the caller, never cast."
  def changeset(event, attrs) do
    event
    |> cast(attrs, [
      :seq,
      :kind,
      :name,
      :call_id,
      :content,
      :is_error,
      :is_correction,
      :tokens,
      :timestamp
    ])
    |> validate_required([:seq, :kind])
  end
end
