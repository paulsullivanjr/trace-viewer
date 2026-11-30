defmodule TraceViewer.ImporterTest do
  use ExUnit.Case, async: true

  test "for_kind finds the importer for a source kind" do
    assert TraceViewer.Importer.for_kind(:claude_code) == TraceViewer.Importers.ClaudeCode
    assert TraceViewer.Importer.for_kind(:eval_runs) == TraceViewer.Importers.EvalRuns
    assert TraceViewer.Importer.for_kind(:harness) == nil
  end
end
