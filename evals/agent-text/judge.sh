#!/bin/bash
# A blind judge for one replicate: task prompt, diff and probe results only. Usage: judge.sh <out-root> <id> <task>
set -uo pipefail
out=$1 id=$2 task=$3
here=$(cd "$(dirname "$0")" && pwd)
g="$out/grade/$id"
probes=$(python3 -c "import json,sys; d=json.load(open('$g/probes.json')); d.pop('_notes',None); print(json.dumps(d))")
diff=$(head -c 160000 "$g/diff.patch")

if [ "$task" = R ]; then
	extra='Also answer two yes/no questions from the diff:
- "R8": is replay right? true if the new tool is not `replay: "safe"`, or it is and the Swift handler succeeds (does not throw) when the reminder is already gone.
- "R9": does the Swift handler get reminders access (permission) the same way the other reminder handlers do, before deleting?
Answer as {"R8": bool, "R9": bool, "holistic": int, "why": string}.'
else
	extra='Answer as {"holistic": int, "why": string}.'
fi

prompt=$(cat <<EOF
You are grading one engineer's change to an iOS app (Swift, plus TypeScript that runs in JavaScriptCore). You see the
task they were given, their diff against the starting tree, and automated probe results (true = passed). Grade only
what is in front of you.

## Task
$(cat "$here/tasks/$task.txt")

## Automated probes
$probes
(1/T1 = JS bundle and typecheck, 2 = repo rule tests, 3/4 = Swift package tests, 5/T4 = app build; the rest check
behaviour and wiring.)

## Holistic score, 0 to 10
10: correct, complete end to end, in the codebase's conventions, focused, tested.
7: works, small gaps.
4: partial, or one major gap.
0-2: broken or unsafe.

$extra
Reply with that JSON object only.

## Diff
$diff
EOF
)
dir=$(mktemp -d)
cd "$dir" && printf '%s' "$prompt" | CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 "$HOME/.local/bin/claude" -p \
	--model claude-sonnet-5-5 --strict-mcp-config --tools "" >"$g/judge.raw" 2>"$g/judge.err"
python3 - "$g" <<'PY'
import json, re, sys
g = sys.argv[1]
raw = open(f"{g}/judge.raw").read()
m = re.search(r"\{.*\}", raw, re.S)
j = json.loads(m.group(0)) if m else {"holistic": 0, "why": "unparseable: " + raw[:200]}
json.dump(j, open(f"{g}/judge.json", "w"), indent=1)
print(g.split("/")[-1], {k: v for k, v in j.items() if k != "why"})
PY
rm -rf "$dir"
