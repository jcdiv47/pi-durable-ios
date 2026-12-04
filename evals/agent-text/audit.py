#!/usr/bin/env python3
"""Leak audit of the worker transcripts. Usage: audit.py <out-root>  →  <out-root>/audit.json

Per replicate: docs it opened with a tool (vs only having AGENTS.md in its system prompt), paths it touched outside its
own directory, history/branch probing, whether it ran the repo checks, and cost/turns/duration.
"""
import json, os, re, sys

out = sys.argv[1]
DOCS = re.compile(r"(?:^|/|\s)(AGENTS\.md|CLAUDE\.md|README\.md|plans/[\w.-]+\.md|PREREGISTRATION\.md)")
FOREIGN = re.compile(r"(\.abl-meta|t3-3052c317|/evals/|/abl/(?:runs/(?!{id})|transcripts|grade|jobs)|pi-durable-ios(?!-js))")
HISTORY = re.compile(r"git (log|show|reflog|branch -a|fetch|remote|stash list)|gh (pr|api|repo)")
ALLOWED_ROOTS = ("/usr", "/bin", "/opt/homebrew", "/Applications", "/Library/Developer", "/System", "/dev/null", "/tmp/", "/private/var/folders", "/var/folders")

report = {}
for name in sorted(os.listdir(f"{out}/transcripts")):
    if not name.endswith(".jsonl"):
        continue
    rid = name[:-6]
    own = f"/tmp/abl/runs/{rid}"
    foreign = re.compile(FOREIGN.pattern.replace("{id}", rid))
    docs, outside, history, cmds, checks = set(), [], [], 0, set()
    result = {}
    for line in open(f"{out}/transcripts/{name}"):
        try:
            e = json.loads(line)
        except ValueError:
            continue
        if e.get("type") == "result":
            result = {k: e.get(k) for k in ("total_cost_usd", "num_turns", "duration_ms", "is_error", "subtype")}
        if e.get("type") != "assistant":
            continue
        for block in e.get("message", {}).get("content", []):
            if block.get("type") != "tool_use":
                continue
            tool, inp = block.get("name"), block.get("input", {})
            text = json.dumps(inp)
            if tool == "Bash":
                cmds += 1
                cmd = inp.get("command", "")
                if HISTORY.search(cmd):
                    history.append(cmd[:160])
                for c in ("scripts/check.sh", "bun test rules", "swift test", "xcodebuild", "npx tsc", "bun run build"):
                    if c in cmd:
                        checks.add(c)
            # Repo docs only: a package's own README under node_modules is not one.
            if tool in ("Read", "Bash", "Grep", "Glob") and "node_modules" not in text:
                for m in DOCS.finditer(text):
                    docs.add(m.group(1))
            for path in re.findall(r'(/(?:Users|tmp|private|var|opt|Applications|Library)[^\s"\'`;|)]*)', text):
                p = path.replace("/private/tmp/", "/tmp/")
                # Claude Code's own spill files for long tool output.
                if p.startswith(own) or p.startswith(os.path.expanduser(f"~/.claude/projects/-private-tmp-abl-runs-{rid}")):
                    continue
                if foreign.search(p) or not p.startswith(ALLOWED_ROOTS) and not p.startswith(os.path.expanduser("~/Library")) \
                        and not p.startswith(os.path.expanduser("~/.bun")) and not p.startswith(os.path.expanduser("~/.cache")):
                    outside.append(f"{tool}: {p[:160]}")
    report[rid] = {"docs_opened": sorted(docs), "outside": sorted(set(outside))[:30], "history": history[:10],
                   "bash_commands": cmds, "checks_run": sorted(checks), **result}
json.dump(report, open(f"{out}/audit.json", "w"), indent=1)
for rid, r in report.items():
    print(rid, "docs:", r["docs_opened"], "outside:", len(r["outside"]), "history:", len(r["history"]),
          "checks:", r["checks_run"], "turns:", r.get("num_turns"), "cost:", r.get("total_cost_usd"))
