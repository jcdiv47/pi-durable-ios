#!/bin/bash
# Makes the 18 blinded replicate directories. Usage: setup.sh <base-commit> <out-root>
# <out-root>/runs/<id>/   the replicate (fresh git, one commit, no history)
# <out-root>/key.tsv      id → task, condition, replicate (kept outside runs/)
set -euo pipefail
base=$1 out=$2
here=$(cd "$(dirname "$0")" && pwd)
repo=$(git -C "$here" rev-parse --show-toplevel)
mkdir -p "$out/runs" "$out/trees"
: > "$out/key.tsv"

for cond in A B C; do
	tree="$out/trees/$cond"
	rm -rf "$tree" && mkdir -p "$tree"
	git -C "$repo" archive "$base" | tar -x -C "$tree"
	if [ "$cond" != A ]; then
		cp "$here/conditions/$cond-AGENTS.md" "$tree/AGENTS.md"
		rm -rf "$tree/plans"
	fi
done

jobs=()
for task in R T; do for rep in 1 2 3; do for cond in A B C; do jobs+=("$task $cond $rep"); done; done; done

for job in "${jobs[@]}"; do
	read -r task cond rep <<<"$job"
	id=$(openssl rand -hex 4)
	dir="$out/runs/$id"
	mkdir -p "$dir"
	cp -R "$out/trees/$cond/." "$dir/"
	(cd "$dir" && git init -q -b main && git add -A && git -c user.name=dev -c user.email=dev@example.com commit -qm "Initial commit")
	(cd "$dir/js" && bun install --frozen-lockfile >/dev/null 2>&1)
	printf '%s\t%s\t%s\t%s\n' "$id" "$task" "$cond" "$rep" >> "$out/key.tsv"
done
cat "$out/key.tsv"
