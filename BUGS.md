# E2E browser test: bugs and friction

Tested 30 Nov 2026 through a real browser (Playwright), keyboard first, against
`E2E=1 PORT=4055 mix phx.server` (database `trace_viewer_e2e`, fixtures in
`test/e2e_fixtures/`). Your dev database and `~/.claude` were not touched.

**Data used:** the 7 Claude Code fixture sessions (plain, injected system messages,
correction, tool errors, subagents nested / `agent-*.jsonl` / sidechain), 20 generated
`api` sessions, one with a 200 KB tool result, one empty session (skipped by the importer,
so a no-event trace was inserted directly into the E2E database), and the 4 eval runs
(conditions "with skill" / "without"). 23 traces were annotated by keyboard to known values,
then every count was checked by hand or against SQL.

No server errors were logged during the whole run, and no browser console errors appeared.

Severity: **blocker** = can't use the flow · **major** = data loss or a spec'd flow missing ·
**minor** = wrong or missing detail with a workaround.

---

## Bugs

### 1. Re-importing a changed session clears its pinned "first problem"

**Status: fixed** (phase 2, with a test).

- **Severity:** major (silent annotation data loss)
- **Steps:**
  1. Open a queue, click a card on a Claude Code trace, press `x` (pinned "step 3").
  2. The session file gains a line (as happens whenever a real session is resumed).
  3. Import page → Import now ("1 changed").
  4. Open the trace again.
- **Expected:** "Re-importing updates traces in place and never touches annotations"
  (spec, and the Import page text). The pin stays on step 3.
- **Actual:** "Not pinned". `annotations.first_problem_event_id` went from 162 to NULL,
  because the trace's events are replaced with new rows (new ids). Verdict, note and modes
  survive; the pin doesn't. Unchanged sessions are fine.
- **Screenshot:** `test/e2e_screenshots/bug-reimport-loses-pin.png`

### 2. Traces page: a trace can't be opened (`enter` does nothing, cards have no link)

**Status: fixed** (phase 2, with a test).

- **Severity:** major (spec'd flow missing)
- **Steps:** `/traces?source=1`, press `j` to highlight a card, press `enter`. Or click a card.
- **Expected:** spec hotkeys: `enter` = open (traces list). The mockup shows a `>` per card.
- **Actual:** Nothing happens; cards contain no link. A trace can only be read by first
  adding it to a queue. This also makes every click-through from the Failure modes page and
  the Queues sidebar a dead end: you get the right list but can't open any of it.
- **Screenshot:** `test/e2e_screenshots/traces-enter-and-help-do-nothing.png`

### 3. A note typed just before reload or closing the tab is lost

**Status: fixed** (phase 2, with a test).

- **Severity:** major (data loss; spec: "every change saves immediately, so nothing is lost")
- **Steps:** Review screen, press `n`, type a note, reload (or close the tab) within about
  half a second, without pressing `esc` or leaving the field.
- **Expected:** The note is there after reload.
- **Actual:** The note is empty. The note and ideal-output fields use `phx-debounce="500"`,
  so the pending change is dropped. Leaving the field (`esc`, `j`, clicking Next) does save it.
- **Screenshots:** `test/e2e_screenshots/bug-note-lost-before-reload.png`,
  `test/e2e_screenshots/bug-note-lost-after-reload.png`

### 4. Two tabs on the same trace silently overwrite each other

**Status: fixed** (phase 2, with a test).

- **Severity:** major (silent data loss)
- **Steps:** Open `/queues/2?trace=26` in tabs A and B. In A press `b` and write
  "Note from tab A", `esc`. In B (still showing the old state) write "Note from tab B", `esc`.
- **Expected:** B sees A's changes live, or at least B's save doesn't silently discard them.
- **Actual:** B never updates (still shows Good after A pressed `b`). Saved result:
  `bad | Note from tab B`. A's note is gone, and tab A still shows "Note from tab A" next
  to "Saved".
- **Screenshots:** `test/e2e_screenshots/robust-two-tabs-A.png`,
  `test/e2e_screenshots/robust-two-tabs-B.png`

### 5. Pinning the first problem needs the mouse

**Status: fixed** (phase 2, with a test).

- **Severity:** major (spec: "a whole queue can be reviewed without the mouse")
- **Steps:** Review screen. Try to select a card by keyboard, then press `x`.
- **Expected:** Some key selects a card (or `e`/`E` selects the error it jumps to), then `x` pins it.
- **Actual:** A card can only be selected by clicking it. After `e` jumps to an error,
  `x` does nothing, with no message.
- **Screenshot:** `test/e2e_screenshots/friction-x-after-e-noop.png`

### 6. `?` hotkey overlay only exists on the review screen

**Status: fixed** (phase 2, with a test).

- **Severity:** minor
- **Steps:** Press `?` on Traces or on Queues.
- **Expected:** spec: `?` = hotkey overlay, "everywhere".
- **Actual:** Nothing happens (there's a one-line hint on Traces only).
- **Screenshots:** `test/e2e_screenshots/traces-enter-and-help-do-nothing.png`,
  `test/e2e_screenshots/queues-no-hotkeys.png`

### 7. Queues page has no keyboard navigation (`enter` to open)

**Status: fixed** (phase 2, with a test).

- **Severity:** minor
- **Steps:** `/queues`, press `j`, then `enter`.
- **Expected:** spec: `enter` = open, on "traces list, queues".
- **Actual:** No key hook on the page; nothing is highlighted and `enter` does nothing.
- **Screenshot:** `test/e2e_screenshots/queues-no-hotkeys.png`

### 8. Failure-mode key numbers change when modes are added or renamed

**Status: fixed** (phase 2, with a test).

- **Severity:** minor
- **Steps:** With modes "false success" (`1`) and "wrong tool" (`2`), accept the
  suggestion "did extra work" (or rename any mode).
- **Expected:** `1` keeps meaning the same mode while you work through a queue.
- **Actual:** Numbers are alphabetical, so "did extra work" became `1` and "false success"
  moved to `2`. Muscle memory now tags the wrong mode.
- **Screenshot:** `test/e2e_screenshots/bug-mode-numbers-shift.png`

### 9. Search can't find file names or identifiers

**Status: fixed** (phase 2, with a test).

- **Severity:** minor
- **Steps:** `/traces?source=1`, search `home_live` (it's in a tool call's `file_path`
  in "Add a counter to the home page").
- **Expected:** That trace is found.
- **Actual:** No results. Postgres English full-text search treats
  `lib/shop_web/live/home_live.ex` as one token. Plain words in event content
  (e.g. `failures`) are found.
- **Screenshot:** `test/e2e_screenshots/bug-search-identifier.png`

### 10. Long tool results are cut at 20,000 characters with no way to see the rest

**Status: fixed** (phase 2, with a test).

- **Severity:** minor (principle 1, "all context in one place")
- **Steps:** Open "Show me the full log of the last test run" (200 KB result), click Show more.
- **Expected:** The full result is reachable somehow.
- **Actual:** Shows 20,000 characters, then "… 180,889 more characters not shown".
  Nothing opens the rest. (Rendering is fast: about 95 ms page load.)
- **Screenshot:** `test/e2e_screenshots/robust-long-tool-result-expanded.png`

### 11. Metadata card says "Tool errors 0" on a trace flagged with a tool error

**Status: fixed** (phase 2, with a test).

- **Severity:** minor
- **Steps:** Open "Add flags table with per-env state" (nested-0005).
- **Expected:** The card agrees with the flag and the red error card inside the subagent.
- **Actual:** The Traces list shows the tool-error flag and a red error card is in the
  subagent block, but the card says "Tool errors 0" (subagent errors aren't counted there).
- **Screenshot:** `test/e2e_screenshots/review-subagent-21.png`

### 12. Accepting a suggestion into an existing mode drops its definition

**Status: fixed** (phase 2, with a test).

- **Severity:** minor
- **Steps:** Categorise, get a suggestion named like an existing mode ("false success",
  with a definition), accept it.
- **Expected:** The existing mode, which has no description, takes the suggested definition.
- **Actual:** Tags are merged correctly (no duplicate mode), but the description stays empty.
  New modes do get their definition.
- **Screenshot:** `test/e2e_screenshots/categorise-after-accept.png`

---

## Friction (works, but awkward)

- **`q` popover isn't keyboard-friendly.** `q` opens "Add N traces to…" but focus stays
  on the page. Tab walks through every checkbox in the list before reaching the name field
  or the existing-queue buttons, so you reach for the mouse.
  (`test/e2e_screenshots/friction-q-popover-no-focus.png`)
- **New failure mode loses focus.** After typing a new mode and pressing Enter, focus
  leaves the field, so adding a second one needs another click. No key focuses that field.
- **`x` with no selected card does nothing, silently.** A short message ("click a card
  first") would help.
- **Queues sidebar mode tags drop the source.** They link to `/traces?mode=1`, which lands
  on "Choose a source" (one extra click; the mode filter is kept).
  (`test/e2e_screenshots/queues-mode-click-through.png`)
- **Eval runs all look the same.** The Traces list and the queue's left column show only the
  task ("Add a counter LiveView"), with no condition or repeat, so four runs are
  indistinguishable until opened. Runs without `timings` show no date.
  (`test/e2e_screenshots/eval-runs-list.png`)
- **Subagent report shown twice.** The subagent's last message ("Subagent") and the
  `Report` card have the same text. (`test/e2e_screenshots/review-subagent-22.png`)
- **Every `j`/`k` in review adds a browser history entry.** Back/forward work correctly,
  but leaving a 30-trace queue with Back takes 30 presses.
- **Misleading Categorise error.** A broken JSON list (`[{"name": ... oops`) gets
  "No JSON list found" rather than "invalid JSON". The pasted text is kept, which is good.
  (`test/e2e_screenshots/categorise-invalid-json.png`)
- **Annotations CSV `trace_id` is the database id** (e.g. `27`), not the session id / `run_id`,
  so a row can't be traced back to its file. (The column set and order follow the step 11
  plan, not the spec's older list; that looks intentional.)
- **Whose breakdown "(none)" row** counts aren't clickable, unlike the other rows.
- **No keys for:** choosing the source, Select all, the Unannotated-only toggle.
- **Import page** only shows new/changed/unchanged after importing, not before
  (spec: "show what was found").
- **Button label:** "Import new sessions" also appears for Eval runs.

---

## Summary

| Flow | Result | Notes |
|---|---|---|
| Import page: import both sources | Pass | 27 + 4 new; empty session skipped |
| "Import new sessions" button | Pass | new session appears without reload |
| Re-import: no duplicates, queues kept | Pass | counts identical, 1 changed / 27 unchanged |
| Re-import keeps annotations | **Fail** | pin lost on changed sessions (bug 1) |
| Traces: source required | Pass | |
| Traces: status, flags, project, dates, custom range | Pass | all checked against SQL |
| Traces: search | Pass (partial) | words yes, identifiers no (bug 9) |
| Traces: every sort | Pass | order identical to SQL |
| Traces: filters in URL survive reload, back/forward | Pass | |
| Traces: badges + good-rate CI only at 10+ | Pass | 16/23 → 49–84%, 15/20 → 53–89% (hand-checked) |
| Traces: `j`/`k`, `space`, `/`, `q`, Select all | Pass | |
| Traces: `enter` to open, `?` | **Fail** | bugs 2, 6 |
| Queues: `q` to new and existing queue | Pass | popover needs the mouse (friction) |
| Queues: no duplicates | Pass | "Added 6 (2 were already in it)" |
| Queues: list counts | Pass | |
| Queues: `enter`, `?` | **Fail** | bugs 6, 7 |
| Review: three columns, card order, metadata card | Pass | |
| Review: errors highlighted | Pass | |
| Review: system cards hidden, `c` toggles | Pass | |
| Review: subagents (nested, agent file, sidechain) | Pass | report shown twice (friction) |
| Review: `j`/`k`/`u`, `g`/`b`/`s`, `1`–`9`, `n`, `i`, `w`, `e`/`E`, `o`, `esc`, `?` | Pass | |
| Review: `x` pin | **Fail** | needs the mouse (bug 5) |
| Review: keys ignored while typing | Pass | |
| Review: autosave survives reload | **Fail** | lost if reloaded within 0.5 s (bug 3); fine otherwise |
| Review: Unannotated only | Pass | |
| Categorise (Manual): copy prompt, valid and invalid JSON | Pass | only notes sent; unknown ids dropped |
| Categorise: accept, rename, merge, reject | Pass | definition dropped on existing mode (bug 12) |
| Failure modes: counts vs hand count | Pass | |
| Failure modes: Wilson 5/20 | Pass | shows 11–47% |
| Failure modes: breakdowns, weekly trend | Pass | whose, project, source, model, week |
| Failure modes: click-through | Pass | lands on a list you can't open (bug 2) |
| Failure modes: rename, merge (history kept), split | Pass | |
| Eval runs: import, condition filter | Pass | runs look identical in lists (friction) |
| Export: annotations CSV | Pass | BOM, CRLF, multi-line note in one cell, step 11 column order |
| Export: failure-mode counts CSV | Pass | |
| Export: JSONL with / without messages | Pass | filtered exports also correct |
| Robustness: empty queue | Pass | |
| Robustness: trace with no events | Pass | "This trace has no steps" |
| Robustness: very long tool result | Pass (partial) | fast; rest unreachable (bug 10) |
| Robustness: back / forward | Pass | |
| Robustness: two tabs on one trace | **Fail** | bug 4 |
| Keyset pagination at 10,000 traces | Not tested | 33 traces only |
| ClaudeCli categorise backend | Not tested | Manual backend only, as asked |
