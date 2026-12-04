# Agent-text ablation: results

Pre-registered in `PREREGISTRATION.md` (commit `b8b1dd4`) before any run. 18 runs, `claude-opus-5-5`, judge
`claude-sonnet-5-5`. Per-run scores, failed probes and the judge's reasons are in `results/scorecard.json`, and
`results/key.tsv` unblinds the run IDs. The blinded diffs and per-run probe files stay out of the repo: 18 unmerged
implementations of the same two tools would only mislead a search.

## Scorecard (binary 0–10 + holistic 0–10)

| | Text | R scores | T scores | R median | T median | Score | Mean cost R / T |
|---|---|---|---|---|---|---|---|
| A | 26,882 bytes (`AGENTS.md` + `plans/`) | 16, 18, 18 | 18, 18, 18 | 18 | 18 | 18.0 | $3.19 / $1.02 |
| B | 1,896 bytes (judgment calls) | 18, 15, 18 | 19, 19, 18 | 18 | 19 | 18.5 | $2.37 / $0.91 |
| C | 361 bytes (root only) | 19, 19, 18 | 17, 19, 18 | 19 | 18 | 18.5 | $2.78 / $0.81 |

Rule: B − C = +0.0 → C. A − C = −0.5 → C. **C wins; A and B are deleted.** No failure recurred (≥ 3 runs, or ≥ 2 in
one condition), so no new check is owed.

## What the transcripts show

- `plans/` was never opened by any run. The 22 KB `AGENTS.md` was never read with a tool either (it was in the system
  prompt); in every A run of task T the agent *edited* it to add Tavily to the layout tour: the text costs upkeep on
  every change. A's T diffs averaged 165 added lines against B's 87 and C's 66.
- A's text does not mention `js/rules` or `scripts/check.sh`, and no A run on T ran `bun test rules`; they passed it
  anyway. Every B and C run ran `scripts/check.sh`, which the short texts point to.
- Leaks: none of another condition's text. One run (B) listed `/tmp/abl/runs/` (sibling IDs, nothing opened); two
  drove the shared simulator. Counted, as pre-registered.

## Where text hurt or helped

- Helped: nothing measurable. Every probe a rule could fail was already a check, and all 18 runs passed every
  check-based probe.
- Hurt: A cost the most on R and produced the largest diffs, including doc churn. B states the replay rule outright,
  yet its one weak run (R, 15) was a replay-safe delete that throws when the reminder is already gone (R8): the
  sentence did not prevent it.

## Grading notes (disclosed, not post-hoc changes)

- The R behaviour probe first installed its fake `__native` after `native.ts` had captured it, so every call failed.
  Fixed in the harness before scoring; the 5 runs graded with it were regraded and re-judged in full (the
  first grades are not kept).
- One A run (R, 16) fails R6 because its tool reads a durable memo (`api.memo`) and checks the title with a
  `reminders.get` first: valid, but outside what the probe's fake API supports. Kept as scored. Even at 20, A's R
  median stays 18, so the result does not change.

## Limits

Three runs per cell and near-ceiling scores: this detects a ≥ 2-point effect, not a small one. Both tasks add a tool;
judgment rules the tasks do not touch (entry points waiting for idle, the attachment sweep, the kill test) were not
measured, and they leave with B under the pre-registered rule.
