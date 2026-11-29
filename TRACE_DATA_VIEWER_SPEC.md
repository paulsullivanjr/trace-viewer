# Trace data viewer: spec

A Phoenix LiveView app for reading AI traces, annotating them fast, and counting
failure modes. It follows the principles in Hamel Husain's "A Field Guide to
Rapidly Improving AI Products" (section 2, "The Most Important AI Investment: A
Simple Data Viewer"), and takes its overall structure from the data viewer shown
there (runs, annotation queues, a three-column review screen, and error
categorisation), adapted to our traces rather than copied.

**Supersedes** `TRACE_VIEWER_SPEC.md` and `TRACE_VIEWER_DELEGATIONS.md`: everything
they described is included here. `review_sessions.py` and `review_delegations.py`
stay as reference implementations for parsing Claude Code sessions.

## Ground rules for building this

- Build one step at a time from the build order. Stop after each step, show me
  what changed and the test output, and wait for me before the next step.
- Tests first for all parsing, filtering and counting logic.
- Local only. Read-only access to `~/.claude` and any trace folders; the app copies
  what it needs into its own database and never writes back.
- Work data stays on this machine. No external services, no telemetry, no CDN
  assets. The only model calls are the optional categorise step, through the local
  `claude` CLI.
- Use Phoenix 1.8 conventions, the generated core components and Tailwind. Follow
  the project's AGENTS.md/CLAUDE.md.

## The five principles this app must meet

| Principle | How the app meets it |
|---|---|
| 1. **All context in one place** | The review screen shows the full conversation, every tool call and result, subagent work nested inline, and the metadata for that trace. No jumping to other systems. |
| 2. **Feedback is trivial to capture** | Good / Bad is one click or one key. Failure-mode tags are one key each. Everything autosaves. |
| 3. **Open-ended feedback** | A free-text note on every trace, plus "first problem" pinned to the exact step where it went wrong. Notes come first; categories come later. |
| 4. **Quick filtering and sorting** | Source is a required filter (like a channel); annotation status, verdict, flags, project and dates are optional filters; all kept in the URL. |
| 5. **Hotkeys** | Every review action has a key; a whole queue can be reviewed without the mouse. |

---

## Concepts

| Term | Meaning |
|---|---|
| **Source** | A kind of trace: Claude Code sessions, harness runs, later review-orchestrator runs and parity pairs. Plays the role of the "channel" in the article's example. |
| **Trace** | One run: a session, a harness task, a review run. |
| **Annotation queue** | A named set of traces chosen for review together, e.g. "Flag service sessions, week 48" or "Harness tasks 1–20". Queues keep review sessions focused and give each analysis a clear scope. |
| **Annotation** | Your verdict on one trace: good / bad, note, failure-mode tags, whose problem, first problem. |
| **Failure mode** | A category of problem, created from notes (by you, or suggested by the categorise step). |

## Sources (what it can show)

Each kind of trace has an **importer** that turns it into the common data model,
and a **metadata card** that shows what matters for that kind. Build the first two;
the rest come later.

| Source | Input | Metadata card shows |
|---|---|---|
| **Claude Code sessions** (first) | `~/.claude/projects/**/*.jsonl`, including subagent transcripts in any layout (nested folders, `agent-*.jsonl`, sidechain events) | Project, git branch, model, duration, tokens, corrections, tool errors, files edited, subagents used |
| **Harness runs** (second) | `traces/task_NN.json` and `results.csv` from `run_tasks.py` | Task, model, steps, blocked commands, truncations, `mix test` result afterwards |
| Review orchestrator runs (later) | Its database or exported findings, linked by session id | Agent, version, findings, cost |
| Parity eval pairs (later) | `results.jsonl` + `labels.csv` | Request type, old outputs, new output, side-by-side diff |

Use an Elixir behaviour, `TraceViewer.Importer`, with `discover/1`, `import/2` and
`metadata_card/1`, so new sources plug in without touching the rest of the app.

## Data model (Postgres)

- `sources`: kind, name, root path, last imported at
- `traces`: source_id, external_id (unique per source), title (first real user
  message or task), project, started_at, updated_at, duration_ms, model,
  input/output tokens, cost_usd, outcome (e.g. `tests_pass`, `tests_fail`,
  `unknown`), metadata (map), flags (correction, tool_error, blocked, truncated,
  hit_step_limit), event_count
- `events`: trace_id, seq, parent_event_id (subagent events nest under the call that
  started them), kind (`user`, `assistant`, `tool_call`, `tool_result`, `system`,
  `subagent`), name (tool or agent), call_id, content (text), is_error, tokens,
  timestamp
- `queues`: name, description, source_id (nullable), inserted_at, updated_at
- `queue_items`: queue_id, trace_id, position
- `annotations`: trace_id, reviewer, verdict (`good` / `bad` / `skip`), note,
  first_problem_event_id (nullable), whose (`claude_work` / `claude_review_missed` /
  `not_claude` for Claude Code; `model` / `harness` / `task` for harness runs),
  timestamps. One annotation per trace per reviewer, shared across queues.
- `failure_modes`: name, description, color, merged_into_id (nullable)
- `annotation_failure_modes`: annotation_id, failure_mode_id
- `categorisations`: queue_id (nullable = all), run_at, model, raw_output, status;
  `categorisation_suggestions`: categorisation_id, name, definition, annotation_ids,
  accepted (nullable boolean)

Classify injected messages (system reminders, command caveats, skill bodies,
compaction summaries, `isMeta` events) as `system`, using the same rules as
`review_sessions.py`, so "your messages" means messages you actually typed.
Flag a user message as a possible correction using the same word list.

---

## Screens

Top navigation: **Home · Traces · Queues · Failure modes · Import**. Dark top bar,
light content area, cards with clear headings, colour only for meaning: green for
good, red for bad and errors, amber for flags, grey for system events and neutral
counts.

### 1. Traces: search, filter, select, add to a queue

```
+----------------------------------------------------------+------------------------+
| [ ] Select all   Search [ / "migration"           ]      | [ Add to queue ▾ ]     |
|        Good rate 71% (95% CI 64–77%) · 233 traces · 84 ✓ |                        |
+----------------------------------------------------------+ Source (required)      |
| [ ] Add flags table with per-env state         ✔ good  > |  [ Claude Code ]       |
|     flag-service · 28 Nov 14:02 · 4m · $0.42 · ⚠ ❌       |  [ Harness runs ]      |
| [ ] Fix failing LiveView test for the counter  ○       > | Filters                |
|     shop · 28 Nov 11:15 · 9m · $0.18 · ⚠                  |  [ Annotated ]         |
| [ ] Rename module Sandbox to Toolbox           ✖ bad   > |  [ Not yet annotated ] |
|     sandbox · 27 Nov 13:20 · 2m · $0.05                  |  [ Good ]  [ Bad ]     |
|                                                          |  Project      [ ▾ ]    |
|   j/k move · space select · enter open · q add to queue  |  Dates  [7d] [30d] [▾] |
|                                                          |  Flags ⚠ ❌ 🚫 ✂        |
|                                                          |  Sort  [newest ▾]      |
|                                                          |  [ Reset ]             |
+----------------------------------------------------------+------------------------+
```

- Each trace is a card: title (first real message or task, not an id), project,
  start time, duration, cost, flag icons, and a status mark (✔ good, ✖ bad,
  ○ not annotated).
- Header badges: total traces in the current filter, how many are annotated, and
  the good rate with a 95% Wilson interval (shown only once 10+ are annotated).
- **Source is required** before anything loads, so one list never mixes very
  different kinds of trace.
- Select with checkboxes (or `space`), then **Add to queue**: pick an existing queue
  or create a new one. "Select all" applies to the current filtered set.
- Search covers titles, notes and event content (Postgres full-text search).
- All filters and the sort live in the URL. Streams and keyset pagination keep the
  list fast at 10,000 traces.

### 2. Queues: list, analyse and categorise

```
+----------------------------------------------------------+------------------------+
| Flag service sessions, week 48                         > | Analyse results        |
|   12 traces · 9 annotated · 4 bad · updated 28 Nov       |  Queue [ All      ▾ ]  |
| Harness tasks 1–20                                     > |  [ Categorise ]        |
|   20 traces · 20 annotated · 3 bad · updated 27 Nov      |                        |
| Rework PRs, November                                   > | Failure modes          |
|   6 traces · 0 annotated · updated 26 Nov                |  false success    (11) |
|                                                          |  did extra work    (7) |
| [ + New queue ]                                          |  vague brief       (6) |
|                                                          |  missed convention (4) |
|                                                          |  no mode yet       (3) |
+----------------------------------------------------------+------------------------+
```

- Each queue card shows its size, progress (annotated / total) and number of bad
  traces, and opens the review screen.
- **Analyse results** (right): choose a queue or All, see the failure-mode counts as
  tags with count badges; clicking a tag opens the matching traces.
- **Categorise** sends **only the notes** of bad traces in that scope (never trace
  content) to `claude -p` and asks for groups with a short name and a one-line
  definition each. The result appears as **suggestions**: accept, rename, merge or
  reject each. Nothing changes until you accept; accepted groups become failure
  modes and are tagged on the matching annotations.

### 3. Queue review: read and annotate (three columns)

```
+---------------------+--------------------------------------+---------------------+
| Flag svc wk 48 (12) | ▾ Trace details                      | Rate this trace     |
| [ Unannotated only ]|   flag-service · opus · flags-table  | [ 👍 Good ][ 👎 Bad ]|
|                     |   4m · 41k/6k tokens · $0.42 · fail  |                     |
| ✔ Add flags table   | ▾ You                       14:02    | Failure modes       |
|   28 Nov 14:02      |   add a flags table with per-env...  | [1] false success   |
| ✖ Fix LiveView test | ▾ Claude                    14:02    | [2] did extra work  |
|   28 Nov 11:15      |   I'll create the migration first... | [+] new mode        |
|>○ Add audit log     | ▸ Tool call · Write          14:03    | Whose problem       |
|   28 Nov 09:40      |   priv/repo/migrations/..._flags.exs | [claude_work    ▾]  |
| ○ Seed data script  | ▾ Tool result · Bash  ❌     14:03    | Note                |
|   27 Nov 17:05      |   1 failure: FlagStateTest ...       | [Claimed tests pass |
|                     | ▸ Subagent · tests (5 steps)         |  without re-running]|
|                     | ▾ Claude          📌 first problem   | First problem       |
|                     |   Done: all tests pass.              |  step 6 (pinned)    |
|                     | ▾ You  ⚠ correction                  | saved ✓             |
|                     |   that's wrong, tests still fail     | [< Back]   [Next >] |
+---------------------+--------------------------------------+---------------------+
```

- **Left column:** the queue's traces with a count badge, a status mark on each
  (✔ ✖ ○), and an **Unannotated only** toggle. The current trace is highlighted.
- **Middle column:** the trace as a stack of collapsible cards, in order:
  - **Trace details** first: the source's metadata card.
  - **You**, **Claude**, **Tool call** (tool name, call id, input as formatted JSON),
    **Tool result** (collapsed to three lines with expand; red when it's an error),
    **Subagent** (a nested block with its brief, its own steps and its report),
    and **System** (grey, hidden by default).
  - Each card shows its timestamp. Long content is collapsed with an expand control.
- **Right column (sticky):** Good / Bad buttons, failure-mode tags (numbered for
  keys `1`–`9`, with "new mode" inline), whose problem, the note, the pinned first
  problem, a "saved" indicator, and Back / Next.
- **Autosave** instead of an Update button: every change saves immediately, so
  nothing is lost when you move on.
- **Pin the first problem:** select a card and press `x` (or click its pin) to mark
  where things first went wrong. It's highlighted and saved on the annotation.

### 4. Failure modes: the full aggregate

- Counts per failure mode for any scope (queue, source, project, dates), with the
  share of bad traces, and the overall bad rate with a 95% Wilson interval.
- Break down by whose, project, source, model or week; clicking a count opens the
  matching traces.
- Rename, describe, merge two modes (history kept with `merged_into_id`), or split
  one by moving selected traces.
- Weekly trend of the top modes, to see whether a fix worked.

### 5. Import

- Choose a source and a root folder; show what was found (new, changed, unchanged).
- Import is idempotent: re-importing updates traces in place and never touches
  annotations or queues.
- `mix traces.import --source claude_code --root ~/.claude/projects --project <substring>`
  does the same from the command line.

## Hotkeys

| Key | Action | Where |
|---|---|---|
| `j` / `k` | next / previous item | traces list, queue review |
| `space` | select / deselect | traces list |
| `q` | add selected to a queue | traces list |
| `enter` | open | traces list, queues |
| `/` | focus search | traces list |
| `g` / `b` / `s` | good / bad / skip | queue review |
| `1`–`9` | toggle failure mode N | queue review |
| `n` | focus the note | queue review |
| `w` | cycle whose | queue review |
| `e` / `E` | jump to next / previous error card | queue review |
| `x` | pin the selected card as the first problem | queue review |
| `c` | show or hide system cards | queue review |
| `o` | expand or collapse all cards | queue review |
| `u` | next unannotated trace | queue review |
| `esc` | leave the note field | queue review |
| `?` | hotkey overlay | everywhere |

Keys are ignored while typing in a text field (except `esc`). Implement them with
one small colocated JS hook per page that pushes events to the LiveView.

## Exports

- Annotations as CSV: trace id, source, project, title, queue(s), verdict, failure
  modes, whose, note, first problem (step number and a one-line excerpt), flags,
  outcome.
- Failure-mode counts as CSV.
- A queue or filtered set as JSONL, for re-use in evals (e.g. a regression set).

---

## Build order (stop after each)

1. **Scaffold and schemas.** `mix phx.new trace_viewer --database postgres`; migrations
   and schemas above; context functions with tests.
2. **Claude Code importer, test first.** Fixtures covering: plain session; injected
   system messages; a correction message; tool errors; subagents in nested files, in
   `agent-*.jsonl` files and as sidechain events. Use `review_sessions.py` and
   `review_delegations.py` as the reference: run them on the same fixtures and check
   the counts match. Then `mix traces.import`.
3. **Traces page:** required source filter, optional filters in the URL, search,
   sorts, status marks, header badges, streams and keyset pagination.
4. **Queues:** select traces and add them to a new or existing queue; queue list
   with size, progress and bad count.
5. **Queue review, read-only:** three columns, collapsible cards, metadata card,
   error highlighting, nested subagent blocks, system cards hidden.
6. **Queue review, annotating:** good / bad / skip, failure-mode tags with number
   keys, whose, note, autosave, Back / Next, unannotated toggle, all hotkeys.
7. **Pin the first problem** (`x`), shown on the card and saved on the annotation.
8. **Analyse and categorise:** failure-mode counts per queue in the Queues sidebar;
   the Categorise step with `claude -p` on notes only, as accept / reject suggestions.
9. **Failure modes page:** full counts, Wilson interval, breakdowns, click-through,
   rename and merge, weekly trend.
10. **Harness importer** and its metadata card (`run_tasks.py` output).
11. **Exports** (CSV and JSONL).
12. **(Later)** Review orchestrator and parity importers; a second reviewer on the
    same queue with agreement and Cohen's kappa shown on the queue.

Start prompt:
> Read TRACE_DATA_VIEWER_SPEC.md. Use review_sessions.py and review_delegations.py as
> references for parsing. Build step 1 only, then stop and show me.

## How to know it's good enough

Use it for one real error analysis (a queue of 30 traces) as soon as step 8 is done,
and time yourself. The target is under 2 minutes per trace, including reading. Every
time you reach for the mouse, or leave the app to find context, write it down: those
are the next improvements.
