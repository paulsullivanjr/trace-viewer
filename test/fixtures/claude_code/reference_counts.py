"""Counts from the reference scripts for the fixtures, printed as JSON. Writes nothing.

Run from the repo root:
    python3 -I test/fixtures/claude_code/reference_counts.py [root]

The root defaults to the fixtures; pass ~/.claude/projects to check real sessions.

The numbers are copied into test/trace_viewer/importers/claude_code_reference_test.exs.
Re-run this after changing a fixture.
"""
import importlib.util, json, pathlib, sys

sys.dont_write_bytecode = True  # importing the scripts must not leave __pycache__ behind

ROOT = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "test/fixtures/claude_code/projects").expanduser()


def load(name):
    spec = importlib.util.spec_from_file_location(name, f"{name}.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


rs, rd = load("review_sessions"), load("review_delegations")

# review_sessions.py: one row per main session file (it globs */*.jsonl; skip agent files).
sessions = {}
for p in sorted(ROOT.glob("*/*.jsonl")):
    if p.name.startswith("agent-"):
        continue
    lines, prompt, n_tools, n_errors, _ts, n_human, n_corr = rs.render(p)
    sessions[p.stem] = {
        "your_messages": n_human,
        "corrections": n_corr,
        "system_messages": sum(1 for l in lines if l.startswith("- ⚙️ system")),
        "tool_calls": n_tools,
        "tool_errors": n_errors,
        "first_prompt": prompt,
    }

# review_delegations.py: same file split and matching as its main(), without writing.
mains, subs = [], []
for f in sorted(ROOT.rglob("*.jsonl")):
    evs = rd.load_events(f)
    (subs if rd.is_subagent_file(f, evs) else mains).append((f, evs))
    side = [e for e in evs if e.get("isSidechain")]
    if side and not rd.is_subagent_file(f, evs):
        by_agent = {}
        for e in side:
            by_agent.setdefault(e.get("agentId") or e.get("sessionId"), []).append(e)
        subs.extend((f, evs2) for evs2 in by_agent.values())

sub_by_brief = {}
for f, evs in subs:
    sub_by_brief.setdefault(rd.norm(rd.first_user_text(evs)), []).append((f, evs))

delegations, used = [], set()
for f, evs in mains:
    for d in rd.find_delegations(evs):
        match = [m for m in sub_by_brief.get(rd.norm(d["brief"]), []) if id(m[1]) not in used][:1]
        n_tools = n_err = None
        if match:
            used.add(id(match[0][1]))
            _, n_tools, n_err = rd.render_transcript(match[0][1])
        delegations.append({
            "session": f.stem, "subagent_type": d["subagent_type"],
            "report_error": d["report_error"], "sub_tool_calls": n_tools, "sub_errors": n_err,
            "you_next_flag": d["you_next_flag"],
        })

print(json.dumps({"sessions": sessions, "delegations": delegations,
                  "unmatched_subagents": len(subs) - len(used)}, indent=2))
