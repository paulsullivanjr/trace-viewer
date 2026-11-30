defmodule TraceViewer.ImportHelpers do
  @moduledoc "Waits for a background import in tests."
  import ExUnit.Assertions

  @doc "Waits for the source's `:import_finished` broadcast and returns the result."
  def wait_for_import(source_id) do
    assert_receive {:import_finished, ^source_id, result}, 5_000
    result
  end
end
