#!/bin/bash
# Runs every replicate in <out-root>/jobs.tsv order (id, task; the condition key lives elsewhere) (interleaved A, B, C), 6 at a time.
# Transcripts go to <out-root>/transcripts/<id>.jsonl, outside the replicates.
set -uo pipefail
out=$1
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$out/transcripts"
export CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1

one() {
	local id=$1 task=$2 out=$3 here=$4
	local dir="$out/runs/$id"
	local start=$(date +%s)
	(cd "$dir" && timeout 3000 "$HOME/.local/bin/claude" -p "$(cat "$here/tasks/$task.txt")" \
		--model claude-opus-5-5 --permission-mode bypassPermissions --strict-mcp-config \
		--output-format stream-json --verbose >"$out/transcripts/$id.jsonl" 2>"$out/transcripts/$id.err")
	echo "$id exit=$? secs=$(($(date +%s) - start))" | tee -a "$out/runs.log"
}
export -f one

cat "$out/jobs.tsv" | xargs -P 6 -L 1 bash -c 'one "$0" "$1" '"\"$out\" \"$here\""
