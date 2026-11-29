defmodule TraceViewer.Fixtures do
  @moduledoc "Small helpers for building test data."
  alias TraceViewer.Traces

  def source_fixture(attrs \\ %{}) do
    {:ok, source} =
      attrs
      |> Enum.into(%{kind: :claude_code, name: "Claude Code", root_path: "/tmp/projects"})
      |> Traces.create_source()

    source
  end

  def trace_fixture(source \\ nil, attrs \\ %{}) do
    source = source || source_fixture()
    attrs = Enum.into(attrs, %{external_id: "session-#{System.unique_integer([:positive])}"})
    {:ok, trace} = Traces.upsert_trace(source, attrs)
    trace
  end
end
