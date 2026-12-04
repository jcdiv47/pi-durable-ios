#!/bin/bash
# Grades (blind) and judges each replicate as soon as its run ends, until all are done. Usage: grade-all.sh <out-root> <base-tree>
set -uo pipefail
out=$1 base=$2
here=$(cd "$(dirname "$0")" && pwd)
total=$(wc -l <"$out/jobs.tsv")
mkdir -p "$out/grade"
while :; do
	done_count=0
	while read -r id task; do
		if [ -f "$out/grade/$id/judge.json" ]; then done_count=$((done_count + 1)); continue; fi
		grep -q "^$id " "$out/runs.log" 2>/dev/null || continue
		"$here/grade.sh" "$out" "$id" "$task" "$base" && "$here/judge.sh" "$out" "$id" "$task"
		done_count=$((done_count + 1))
	done <"$out/jobs.tsv"
	[ "$done_count" -ge "$total" ] && break
	sleep 60
done
echo "all $total graded"
