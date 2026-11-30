defmodule TraceViewer.Categoriser do
  @moduledoc """
  The categorise step: groups the notes of bad traces (never trace content) into
  suggested failure modes. Nothing is tagged until a suggestion is accepted
  (`TraceViewer.Reviews.accept_suggestion/2`).

  The model call is a behaviour with two backends, chosen by
  `config :trace_viewer, :categoriser_backend`:

    * `TraceViewer.Categoriser.ClaudeCli` runs the local `claude -p`.
    * `TraceViewer.Categoriser.Manual` calls nothing: the page shows the prompt for you
      to paste into Claude, and you paste the JSON answer back (`save_answer/2`).

  Unset means ClaudeCli when `claude` is on the PATH, else Manual. Building the prompt
  and parsing the answer are shared, so both give the same suggestions.
  """
  alias TraceViewer.{Repo, Reviews}
  alias TraceViewer.Categoriser.{ClaudeCli, Manual}

  @doc "Asks the model. `:manual` means the person asks it and pastes the answer back."
  @callback ask(prompt :: String.t()) :: {:ok, String.t()} | {:error, String.t()} | :manual

  @doc "Stored on the run as `model`."
  @callback model() :: String.t()

  def backend do
    Application.get_env(:trace_viewer, :categoriser_backend) ||
      default_backend(ClaudeCli.available?())
  end

  def default_backend(true = _claude_available?), do: ClaudeCli
  def default_backend(false), do: Manual

  @doc """
  Runs the step over the reviewer's bad notes in scope (a queue id or `:all`).
  Returns the stored run with its suggestions, `{:error, reason}`, or for the Manual
  backend `{:manual, request}` (the prompt, scope and sent ids; nothing stored yet).
  """
  def run(scope, reviewer, backend \\ backend()) do
    case Reviews.bad_notes(scope, reviewer) do
      [] ->
        {:error, :no_notes}

      notes ->
        request = %{
          scope: scope,
          prompt: prompt(notes),
          annotation_ids: Enum.map(notes, &elem(&1, 0))
        }

        case backend.ask(request.prompt) do
          :manual ->
            {:manual, request}

          {:ok, output} ->
            store(request, backend.model(), output, parse(output, request.annotation_ids))

          {:error, message} ->
            store(request, backend.model(), message, {:error, message})
        end
    end
  end

  @doc """
  Stores a pasted answer to a manual `request` as a run with its suggestions. An answer
  that doesn't parse is `{:error, message}` and stores nothing, so it can be fixed and
  pasted again.
  """
  def save_answer(request, answer) do
    with {:ok, _groups} = parsed <- parse(answer, request.annotation_ids) do
      store(request, Manual.model(), answer, parsed)
    end
  end

  # Every run that got an answer (or failed to) is kept, with what came back.
  defp store(request, model, output, result) do
    queue_id = if request.scope == :all, do: nil, else: request.scope
    {:ok, run} = Reviews.create_categorisation(%{queue_id: queue_id, model: model})

    case result do
      {:ok, groups} ->
        Enum.each(groups, &({:ok, _} = Reviews.add_suggestion(run, &1)))
        {:ok, run} = Reviews.update_categorisation(run, %{status: :done, raw_output: output})
        {:ok, Repo.preload(run, :suggestions)}

      {:error, message} ->
        Reviews.update_categorisation(run, %{status: :failed, raw_output: output})
        {:error, message}
    end
  end

  @doc "The prompt: instructions, then one `[annotation id] note` line per note."
  def prompt(notes) do
    lines = Enum.map_join(notes, "\n", fn {id, note} -> "[#{id}] #{one_line(note)}" end)

    """
    These are a reviewer's notes on AI coding sessions they judged bad, one per line,
    each starting with its id in square brackets.

    Group the notes by the kind of failure they describe. Give each group a short name
    (2 to 4 words, lower case) and a one-line definition, and list the ids of the notes
    in it. A note can be in more than one group. Leave out notes that fit no group.

    Reply with only a JSON array, like:
    [{"name": "false success", "definition": "Claimed the task was done when it wasn't.", "annotation_ids": [12, 31]}]

    Notes:
    #{lines}
    """
  end

  defp one_line(note), do: note |> String.split(~r/\s*\n\s*/, trim: true) |> Enum.join(" ")

  @doc """
  Reads the JSON list of groups from an answer (text around it, like a code fence, is
  fine). Keeps only the ids that were sent and drops groups without a name. Errors are
  messages for the person who pasted the answer.
  """
  def parse(output, sent_ids) do
    with {:ok, json, offset} <- find_list(output),
         {:ok, list} <- decode(json, offset),
         :ok <- check_groups(list) do
      case list |> Enum.map(&group(&1, sent_ids)) |> Enum.reject(&is_nil/1) do
        [] -> {:error, "None of the groups has a name."}
        groups -> {:ok, groups}
      end
    end
  end

  defp find_list(output) do
    case Regex.run(~r/\[.*\]/s, output, return: :index) do
      [{start, length}] ->
        {:ok, binary_part(output, start, length), start}

      nil ->
        {:error, ~s(No JSON list found: the answer should be a list like [{"name": ...}].)}
    end
  end

  defp decode(json, offset) do
    case JSON.decode(json) do
      {:ok, list} ->
        {:ok, list}

      {:error, {:unexpected_end, _}} ->
        {:error, "Not valid JSON: it ends too early."}

      {:error, {_reason, position, _}} ->
        {:error,
         "Not valid JSON: unexpected character at position #{offset + position}, " <>
           "near: #{near(json, position)}"}
    end
  end

  # Up to 15 bytes either side of the position.
  defp near(json, position) do
    start = max(position - 15, 0)
    json |> binary_part(start, min(30, byte_size(json) - start)) |> String.replace_invalid()
  end

  defp check_groups(list) do
    if Enum.all?(list, &is_map/1),
      do: :ok,
      else:
        {:error,
         ~s(The JSON is not a list of groups: each item should be {"name": ..., "definition": ..., "annotation_ids": [...]}.)}
  end

  defp group(%{"name" => name} = g, sent_ids) when is_binary(name) do
    ids = g["annotation_ids"]

    case String.trim(name) do
      "" ->
        nil

      name ->
        %{
          name: name,
          definition: if(is_binary(g["definition"]), do: String.trim(g["definition"])),
          annotation_ids: if(is_list(ids), do: Enum.filter(ids, &(&1 in sent_ids)), else: [])
        }
    end
  end

  defp group(_group, _sent_ids), do: nil
end
