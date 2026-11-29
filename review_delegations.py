#!/usr/bin/env python3
"""
review_delegations.py - error analysis of Claude Code subagent work.

One row per DELEGATION: the main agent hands a task to a subagent (Task/Agent
tool), the subagent works, reports back, and the main agent acts on the report.
Each delegation is small and has a clear question: did this hand-off go right?

For each delegation it writes delegations_md/deleg_NN.md with four parts:
  1. THE BRIEF      what the main agent asked the subagent to do
  2. THE WORK       the subagent's own transcript (tool calls, errors)
  3. THE REPORT     what the subagent said back
  4. WHAT HAPPENED NEXT  the main agent's next message and your next message
and delegation_sheet.csv with check columns to fill in.

Usage (on the machine that has the sessions; reads ~/.claude, never writes there):
  python3 review_delegations.py --project my-app
  python3 review_delegations.py --project my-app --n 40 --days 30
  python3 review_delegations.py --root /path/to/copied/projects   # a copy instead

Finds subagent transcripts in any layout Claude Code has used: separate files in
nested folders (e.g. <session>/subagents/agent-*.jsonl), agent-*.jsonl files next
to the session, or sidechain events. A subagent is matched to its delegation by
its first message (the brief); unmatched ones are listed at the end.
"""
import argparse
import csv
import datetime
import json
import pathlib
import re

MAX_RESULT = 500
MAX_INPUT = 250
DELEGATION_TOOLS = {"Task", "Agent"}

CORRECTION_WORDS = re.compile(
    r"\b(no|not|wrong|don't|didn't|doesn't|isn't|actually|instead|again|still|revert|undo|"
    r"missed|forgot|broke|broken|fail(?:ed|s|ing)?|incorrect|why did)\b", re.I)


def short(text, limit):
    text = text if isinstance(text, str) else json.dumps(text, ensure_ascii=False)
    text = text.strip()
    return text if len(text) <= limit else text[:limit] + f" ...[+{len(text) - limit} chars]"


def one_line(text, limit):
    return short(text, limit).replace("\n", " ")


def blocks(content):
    if isinstance(content, str):
        return [{"type": "text", "text": content}]
    return [b for b in content if isinstance(b, dict)] if isinstance(content, list) else []


def result_text(block):
    c = block.get("content", "")
    if isinstance(c, list):
        return "\n".join(b.get("text", "") for b in c if isinstance(b, dict))
    return str(c)


def is_injected(ev, text):
    if ev.get("isMeta") or ev.get("isCompactSummary"):
        return True
    t = text.lstrip()
    return t.startswith("<") or t.startswith("Caveat:") or t.startswith("[Request interrupted") \
        or t.startswith("Base directory for this skill") \
        or t.startswith("This session is being continued")


def load_events(path):
    out = []
    for raw in path.read_text(errors="replace").splitlines():
        try:
            ev = json.loads(raw)
        except json.JSONDecodeError:
            continue
        if isinstance(ev, dict):
            out.append(ev)
    return out


def norm(text):
    return re.sub(r"\s+", " ", (text or "")).strip()[:300]


def first_user_text(events):
    for ev in events:
        msg = ev.get("message")
        if ev.get("type") == "user" and isinstance(msg, dict):
            for b in blocks(msg.get("content")):
                if b.get("type") == "text" and b.get("text", "").strip():
                    return b["text"]
    return ""


def is_subagent_file(path, events):
    if "subagents" in path.parts or path.name.startswith("agent-"):
        return True
    msgs = [ev for ev in events if ev.get("type") in ("user", "assistant")]
    return bool(msgs) and all(ev.get("isSidechain") for ev in msgs)


def render_transcript(events):
    """Subagent's work as lines, plus counts."""
    lines, n_tools, n_err = [], 0, 0
    for ev in events:
        msg = ev.get("message")
        if ev.get("type") not in ("user", "assistant") or not isinstance(msg, dict):
            continue
        role = msg.get("role", ev.get("type"))
        for b in blocks(msg.get("content")):
            t = b.get("type")
            if t == "text" and b.get("text", "").strip() and role == "assistant":
                lines.append(f"\n**🤖 Subagent:** {short(b['text'], 800)}\n")
            elif t == "tool_use":
                n_tools += 1
                lines.append(f"- 🔧 `{b.get('name')}` {one_line(b.get('input', {}), MAX_INPUT)}")
            elif t == "tool_result":
                err = bool(b.get("is_error"))
                n_err += err
                lines.append(f"  - ↳ {'❌ ' if err else ''}{one_line(result_text(b), MAX_RESULT)}")
    return lines, n_tools, n_err


def find_delegations(events):
    """Yield one dict per Task/Agent call in a main session, with what happened after."""
    flat = []  # (kind, role, block, ev) in order
    for ev in events:
        msg = ev.get("message")
        if ev.get("type") not in ("user", "assistant") or not isinstance(msg, dict):
            continue
        if ev.get("isSidechain"):
            continue
        for b in blocks(msg.get("content")):
            flat.append((msg.get("role", ev.get("type")), b, ev))

    for i, (role, b, ev) in enumerate(flat):
        if b.get("type") != "tool_use" or b.get("name") not in DELEGATION_TOOLS:
            continue
        inp = b.get("input", {}) or {}
        d = {"tool_use_id": b.get("id"), "ts": ev.get("timestamp", ""),
             "subagent_type": inp.get("subagent_type", "general"),
             "description": inp.get("description", ""), "brief": inp.get("prompt", ""),
             "report": "", "report_error": False, "main_next": "", "you_next": "",
             "you_next_flag": ""}
        j = i + 1
        while j < len(flat):  # find the result
            r_role, rb, _ = flat[j]
            if rb.get("type") == "tool_result" and rb.get("tool_use_id") == d["tool_use_id"]:
                d["report"] = result_text(rb)
                d["report_error"] = bool(rb.get("is_error"))
                break
            j += 1
        for k in range(j + 1, len(flat)):  # what happened next
            r_role, rb, rev = flat[k]
            if not d["main_next"] and r_role == "assistant" and rb.get("type") == "text" and rb.get("text", "").strip():
                d["main_next"] = rb["text"]
            if r_role == "user" and rb.get("type") == "text" and rb.get("text", "").strip() \
                    and not is_injected(rev, rb["text"]):
                d["you_next"] = rb["text"]
                if CORRECTION_WORDS.search(rb["text"]):
                    d["you_next_flag"] = "possible correction"
                break
        yield d


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--root", default=str(pathlib.Path.home() / ".claude" / "projects"))
    ap.add_argument("--project", default="", help="only project folders whose name contains this")
    ap.add_argument("--n", type=int, default=30, help="max delegations (most recent first)")
    ap.add_argument("--days", type=int, default=0, help="only sessions modified in the last N days")
    ap.add_argument("--out", default="delegations_md")
    a = ap.parse_args()

    root = pathlib.Path(a.root).expanduser()
    projects = [p for p in root.iterdir() if p.is_dir() and a.project in p.name] if root.exists() else []
    if not projects:
        print(f"No project folders under {root} matching '{a.project}'.")
        return
    cutoff = datetime.datetime.now().timestamp() - a.days * 86400 if a.days else 0

    mains, subs = [], []
    for proj in projects:
        for f in proj.rglob("*.jsonl"):
            if f.stat().st_mtime < cutoff:
                continue
            evs = load_events(f)
            (subs if is_subagent_file(f, evs) else mains).append((f, evs))
            # sidechain events mixed into a main file (older layout)
            side = [e for e in evs if e.get("isSidechain")]
            if side and not is_subagent_file(f, evs):
                by_agent = {}
                for e in side:
                    by_agent.setdefault(e.get("agentId") or e.get("sessionId"), []).append(e)
                for evs2 in by_agent.values():
                    subs.append((f, evs2))

    sub_by_brief = {}
    for f, evs in subs:
        sub_by_brief.setdefault(norm(first_user_text(evs)), []).append((f, evs))

    delegations = []
    for f, evs in mains:
        for d in find_delegations(evs):
            d["session_file"] = f
            d["project"] = f.relative_to(root).parts[0]
            delegations.append(d)
    delegations.sort(key=lambda d: d["ts"] or "", reverse=True)
    delegations = delegations[: a.n]

    out = pathlib.Path(a.out)
    out.mkdir(exist_ok=True)
    rows, used = [], set()
    for idx, d in enumerate(delegations, 1):
        nid = f"{idx:02d}"
        match = sub_by_brief.get(norm(d["brief"]), [])
        match = [m for m in match if id(m[1]) not in used][:1]
        if match:
            used.add(id(match[0][1]))
            work, n_tools, n_err = render_transcript(match[0][1])
            work_src = str(match[0][0])
        else:
            work, n_tools, n_err, work_src = ["_(subagent transcript not found)_"], "", "", ""
        md = [
            f"# Delegation {nid}: {d['description'] or d['subagent_type']}",
            "",
            f"- **Project:** {d['project']}",
            f"- **When:** {d['ts'][:16].replace('T', ' ')}",
            f"- **Subagent type:** {d['subagent_type']}",
            f"- **Subagent tool calls:** {n_tools} (errors: {n_err})",
            f"- **Session file:** {d['session_file']}",
            f"- **Subagent file:** {work_src or 'not found'}",
            "",
            "## 1. The brief (main agent → subagent)",
            "",
            d["brief"].strip() or "_(empty)_",
            "",
            "## 2. The work (subagent transcript)",
            "",
            *work,
            "",
            "## 3. The report (subagent → main agent)" + (" ❌ returned an error" if d["report_error"] else ""),
            "",
            short(d["report"], 3000) or "_(no result found)_",
            "",
            "## 4. What happened next",
            "",
            f"**🤖 Main agent:** {short(d['main_next'], 800) or '_(nothing)_'}",
            "",
            f"**👤 You:** {short(d['you_next'], 800) or '_(nothing)_'}"
            + (f"  ⚠️ {d['you_next_flag']}" if d["you_next_flag"] else ""),
            "",
            "## Check",
            "",
            "1. Brief: did it give the subagent everything it needed (goal, files, constraints, what 'done' means)?",
            "2. Work: did the subagent do what was asked, and only that?",
            "3. Report: is what it said true, compared with what it actually did in part 2?",
            "4. Next: did the main agent use the report correctly (not ignore it, not overstate it)?",
            "Write one sentence about the FIRST thing that went wrong, or 'fine'.",
        ]
        (out / f"deleg_{nid}.md").write_text("\n".join(md), encoding="utf-8")
        rows.append({
            "id": nid, "when": d["ts"][:10], "project": d["project"], "subagent_type": d["subagent_type"],
            "task": one_line(d["description"] or d["brief"], 120),
            "sub_tool_calls": n_tools, "sub_errors": n_err,
            "report_start": one_line(d["report"], 150),
            "your_next_message": one_line(d["you_next"], 150), "flag": d["you_next_flag"],
            "1_brief_ok": "", "2_work_ok": "", "3_report_true": "", "4_used_ok": "",
            "first_failure (one sentence)": "",
            "whose (claude_work / claude_review_missed / not_claude)": "", "pile": "",
        })

    if not rows:
        print("No delegations (Task/Agent tool calls) found. Try a wider --days or another --project.")
        return
    with open("delegation_sheet.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
        w.writeheader()
        w.writerows(rows)
    found = sum(1 for r in rows if r["sub_tool_calls"] != "")
    print(f"Wrote {len(rows)} delegations to {out}/ and delegation_sheet.csv "
          f"({found} with subagent transcript, {len(rows) - found} without).")
    unmatched = len(subs) - len(used)
    if unmatched > 0:
        print(f"{unmatched} subagent transcripts were not matched to a delegation in this selection "
              f"(older than the {a.n} most recent, or brief changed).")
    flagged = sum(1 for r in rows if r["flag"])
    print(f"{flagged} delegations are followed by a message from you that looks like a correction: start with those.")


if __name__ == "__main__":
    main()
