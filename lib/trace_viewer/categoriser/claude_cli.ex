defmodule TraceViewer.Categoriser.ClaudeCli do
  @moduledoc """
  Categoriser backend that runs the local `claude -p <prompt>`. The command comes from
  `config :trace_viewer, :claude_cmd` (default `"claude"`).
  """
  @behaviour TraceViewer.Categoriser

  @impl true
  def model, do: "claude -p"

  @doc "Whether the claude command is on the PATH."
  def available?, do: System.find_executable(cmd()) != nil

  @impl true
  def ask(prompt) do
    case System.find_executable(cmd()) do
      nil ->
        {:error, "The claude CLI wasn't found (#{cmd()})."}

      path ->
        case System.cmd(path, ["-p", prompt], stderr_to_stdout: true) do
          {output, 0} -> {:ok, output}
          {output, status} -> {:error, "claude exited with #{status}: #{String.trim(output)}"}
        end
    end
  end

  defp cmd, do: Application.get_env(:trace_viewer, :claude_cmd, "claude")
end
