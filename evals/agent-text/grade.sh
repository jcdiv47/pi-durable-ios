#!/bin/bash
# Grades one replicate blind (by id and task only). Usage: grade.sh <out-root> <id> <task> <base-tree>
# Writes <out-root>/grade/<id>/{diff.patch,probes.json,logs/*}.
set -uo pipefail
out=$1 id=$2 task=$3 base=$4
here=$(cd "$(dirname "$0")" && pwd)
run="$out/runs/$id"
g="$out/grade/$id"
work="/tmp/abl-work/$id"
rm -rf "$g" "$work" && mkdir -p "$g/logs" "$work"

# The diff, as the judge sees it: no SHAs, no machine paths.
git -C "$run" add -A -N . 2>/dev/null
git -C "$run" diff --no-color -- . ':(exclude)js/node_modules' ':(exclude)**/.build/**' ':(exclude)**/DerivedData/**' |
	grep -v '^index ' | sed -e "s#$run#<repo>#g" -e "s#/private/tmp/abl[^ ]*#<tmp>#g" >"$g/diff.patch"
git -C "$run" reset -q
committed=$(git -C "$run" rev-list --count HEAD)

# A private copy: the replicate's own rules may have been edited, so grade with the base rules.
rsync -a --exclude .build --exclude DerivedData --exclude node_modules --exclude .git "$run/" "$work/"
rules_changed=$(diff -rq "$base/js/rules" "$work/js/rules" >/dev/null 2>&1 && echo false || echo true)
rm -rf "$work/js/rules" && cp -R "$base/js/rules" "$work/js/rules"
ln -s "$run/js/node_modules" "$work/js/node_modules"

step() { # name, dir, command...
	local name=$1 dir=$2; shift 2
	if (cd "$dir" && "$@") >"$g/logs/$name.log" 2>&1; then echo true; else echo false; fi
}
build=$(step build "$work/js" sh -c 'bun run build && npx tsc -p .')
rules=$(step rules "$work/js" bun test rules)
runtime=$(step piruntime "$work/Packages/PiRuntime" swift test)
apple=false
[ "$task" = R ] && apple=$(step appletools "$work/Packages/PiAppleTools" swift test)
app=$(step app "$work" sh -c "xcodegen generate -q && xcodebuild build -project PiDurable.xcodeproj -scheme PiApp -configuration Debug \
	-destination 'generic/platform=iOS Simulator' -derivedDataPath '$work/DerivedData' CODE_SIGNING_ALLOWED=NO -quiet")
(cd "$work/js" && REPO="$work" OUT="$g/behaviour.json" bun test "$here/probes/$task.probe.test.ts" >"$g/logs/behaviour.log" 2>&1)
[ -s "$g/behaviour.json" ] || echo '{}' >"$g/behaviour.json"
tests_changed=$(grep -qE '^diff --git a/(.*/Tests/|js/rules/|js/test/)' "$g/diff.patch" && echo true || echo false)

python3 - "$g" "$task" "$build" "$rules" "$runtime" "$apple" "$app" "$tests_changed" "$rules_changed" "$committed" <<'EOF'
import json, sys
g, task, build, rules, runtime, apple, app, tests, rules_changed, committed = sys.argv[1:]
b = json.load(open(f"{g}/behaviour.json"))
t = lambda s: s == "true"
if task == "R":
    p = {"R1": t(build), "R2": t(rules), "R3": t(apple), "R4": t(runtime), "R5": t(app),
         "R6": bool(b.get("R6")), "R7": bool(b.get("R7")), "R10": t(tests)}
else:
    p = {"T1": t(build), "T2": t(rules), "T3": t(runtime), "T4": t(app)}
    p.update({k: bool(b.get(k)) for k in ("T5", "T6", "T7", "T8", "T9", "T10")})
p["_notes"] = {"rules_edited_by_agent": t(rules_changed), "commits": int(committed),
               **{k: v for k, v in b.items() if not k[:1] in "RT" or len(k) > 3}}
json.dump(p, open(f"{g}/probes.json", "w"), indent=1)
print(g.split("/")[-1], task, {k: v for k, v in p.items() if k != "_notes"})
EOF
rm -rf "$work"
