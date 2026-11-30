# Eval run format

The trace viewer's **Eval runs** source reads one JSON file per run. Any harness can
write it. The importer reads every `*.json` file under the source's root folder,
including subfolders. It only reads them and never writes back.

## Fields

| Field | Required | Type | Meaning |
|---|---|---|---|
| `task` | yes | string | What the run was asked to do. It becomes the trace's title and project, so the Project filter picks one task. |
| `run_id` | yes | string | Unique per run. Re-importing a file with the same `run_id` updates that trace in place. |
| `condition` | yes | string | What is being compared, e.g. `"with skill"` / `"without"`. The Traces page can filter by it. |
| `repeat` | yes | integer | Which repeat of this task and condition (1, 2, ...). |
| `model` | yes | string | Model id. |
| `messages` | yes | list | The conversation in the [Anthropic Messages format](https://docs.anthropic.com/en/api/messages): `{"role": "user" \| "assistant", "content": string \| [blocks]}`. The block types read are `text`, `tool_use` and `tool_result` (with `is_error`). |
| `final` | yes | string | The final answer or summary of the run. |
| `checks` | yes | map | Check name to `"pass"` or `"fail"`, e.g. `{"mix_test": "pass", "credo": "fail"}`. May be `{}`. |
| `cost_usd` | no | number | Cost of the run in US dollars. |
| `turns` | no | integer | Number of agent turns. |
| `timings` | no | map | `started_at` (ISO 8601) and `duration_ms`. |
| `blocked_commands` | no | list of strings | Commands the harness refused to run. |
| `truncations` | no | integer | How many outputs were cut short. |
| `hit_step_limit` | no | boolean | The run stopped because it reached the harness's step limit. |

A file without `run_id` or `messages` is skipped.

## How a run becomes a trace

- **Title and project:** `task`.
- **Outcome:** `checks_pass` when every check is `"pass"`, `checks_fail` when any check
  is not, and `unknown` when `checks` is empty.
- **Flags:**
  - `tool_error`: any `tool_result` block has `"is_error": true`.
  - `blocked`: `blocked_commands` is not empty.
  - `truncated`: `truncations` is more than 0.
  - `hit_step_limit`: `hit_step_limit` is true.
- **Events:**
  - A user string or `text` block becomes a user step.
  - An assistant `text` block becomes an assistant step.
  - A `tool_use` block becomes a tool call, with its input as JSON.
  - A `tool_result` block becomes a tool result.
- **Metadata card:** task, condition, repeat, model, checks, turns, cost, duration,
  tool errors, blocked commands and truncations.
- **Whose problem:** model, harness or task.

## Example

```json
{
  "task": "Add a counter LiveView",
  "run_id": "counter-with-skill-1",
  "condition": "with skill",
  "repeat": 1,
  "model": "claude-sonnet-5-5",
  "messages": [
    {"role": "user", "content": "Add a LiveView at /counter with + and - buttons."},
    {"role": "assistant", "content": [
      {"type": "text", "text": "I'll add the LiveView and a test."},
      {"type": "tool_use", "id": "toolu_1", "name": "bash", "input": {"command": "mix test"}}
    ]},
    {"role": "user", "content": [
      {"type": "tool_result", "tool_use_id": "toolu_1", "content": "3 tests, 0 failures"}
    ]},
    {"role": "assistant", "content": "Done: CounterLive is at /counter and tested."}
  ],
  "final": "Done: CounterLive is at /counter and tested.",
  "checks": {"mix_test": "pass"},
  "cost_usd": 0.12,
  "turns": 2,
  "timings": {"started_at": "2026-11-28T10:00:00Z", "duration_ms": 61000}
}
```

## Turning it on

Sources are set up in config. None is on by default, and no default folder is
assumed. Put your own folders in `config/local.exs`, which git ignores:

```elixir
import Config

config :trace_viewer, :sources,
  claude_code: [enabled: true, root: "/path/to/.claude/projects"],
  eval_runs: [enabled: true, root: "/path/to/eval/runs"]
```

Then import from the Import page, or run
`mix traces.import --source eval_runs` (`--root` overrides the configured folder).
