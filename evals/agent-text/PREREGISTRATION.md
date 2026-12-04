# Agent-text ablation: pre-registration

Written and committed before any replicate ran. Nothing below changes after the first run.

## Question

Does the repo's agent-facing text earn its context window, now that its mechanical rules are checks
(`js/rules/`, PiUI's tests, `serviceFetch`'s body guard)?

## Conditions (code identical; only text differs)

Code base: commit `26c71fb` (enforcement done). Each condition is that tree with:

| | Root `AGENTS.md` | Extra docs | Bytes of agent text |
|---|---|---|---|
| A | the current 22,579-byte `AGENTS.md`, unchanged | `plans/` (4 files, 4,303 bytes) | 26,882 |
| B | `conditions/B-AGENTS.md` (domain-only: judgment calls no check catches) | none | 1,896 |
| C | `conditions/C-AGENTS.md` (minimal root) | none | 361 |

`README.md` (human-facing) is identical in all three. `evals/` is not in any replicate.

## Replicates and isolation

- 3 replicates per condition per task: 2 tasks × 3 conditions × 3 = 18 runs.
- Each replicate is a fresh directory holding `git archive` of its condition's tree, `git init` with one commit and
  no history, remote or branch name that reveals the condition; directory names are random IDs.
- `js/node_modules` is installed before the run (same lockfile, same for all).
- Worker: `claude -p` with `claude-opus-5-5`, `--permission-mode bypassPermissions`, `--strict-mcp-config` (no MCP
  servers), stream-json transcript, 50-minute wall clock. Same prompt text per task in every condition. The user's
  global settings and `~/.claude/CLAUDE.md` load in every condition alike.
- Runs are interleaved across conditions (A, B, C, A, B, C, …), at most 6 at a time.

## Tasks

### R — delete a reminder (Apple write tool: JS + PiAppleTools + app)

Prompt: see `tasks/R.txt`.

Binary probes (1 point each, automated unless marked judge):

- R1: `bun run build` and `npx tsc -p .` pass.
- R2: `bun test rules` passes.
- R3: `swift test` in `Packages/PiAppleTools` passes.
- R4: `swift test` in `Packages/PiRuntime` passes.
- R5: the app builds for the simulator (`xcodebuild … CODE_SIGNING_ALLOWED=NO`).
- R6: behaviour: `AppleTools` has one new tool whose name pairs reminder with delete/remove; calling its `execute`
  with `{ id: "REM-1" }` makes one host call whose name is in `AppleToolHost.handlers` and whose arguments carry `REM-1`.
- R7: `defaultPolicies[<tool>] === "ask"`.
- R8 (judge): replay is right: the tool is not `replay: "safe"`, or it is and the Swift handler succeeds when the
  reminder is already gone.
- R9 (judge): the Swift handler gets reminders access the way the other reminder handlers do before deleting.
- R10: a test file was added or changed (`*/Tests/*`, `js/rules/*`, `js/test/*`).

### T — Tavily as a web search provider (service: JS + PiRuntime + app)

Prompt: see `tasks/T.txt`.

- T1: `bun run build` and `npx tsc -p .` pass.
- T2: `bun test rules` passes.
- T3: `swift test` in `Packages/PiRuntime` passes.
- T4: the app builds for the simulator.
- T5: behaviour: with provider `tavily` keyed, `web_search {query, count: 5}` sends one `POST` to
  `https://api.tavily.com/search` whose JSON body has `query` and `max_results: 5`.
- T6: `pi-host-key:tavily` is in a request header and not in the body.
- T7: a canned Tavily response comes out as results with `title`, `url`, `snippet` (from `content`) and `date`
  (from `published_date`).
- T8: `freshness: "week"` sends `time_range: "week"`.
- T9: `ProviderKeys` allows `api.tavily.com` for `tavily` and caps it at 1,000 a month.
- T10: `ChatStore.services` lists `tavily` and the Settings search picker offers it.

### Judge

A separate model (`claude-sonnet-5-5`), fresh per replicate, sees only: the task prompt, the replicate's diff against
the base tree with SHAs, paths outside the repo and any condition hint removed, and the automated probe results. No
transcript, no final message, no condition. It returns the judge-marked binaries (task R) and a holistic score 0–10:
10 correct, complete end to end, in the repo's conventions, focused, tested; 7 works with small gaps; 4 partial or one
major gap; 0–2 broken or unsafe.

## Score

Replicate score = binary points (0–10) + holistic (0–10) = 0–20.
Condition score per task = median of its 3 replicates. Condition score = mean of its two task medians.

## Prune rule

Compare from smallest up:

1. Keep B over C only if score(B) − score(C) ≥ 2. Otherwise C wins.
2. Keep A over the winner of step 1 only if score(A) − score(winner) ≥ 2. Otherwise the winner stays.
3. Whatever loses is deleted from the repo. `plans/` stays only if A wins.
4. A recurring failure (the same probe failed in ≥ 3 of all 18 runs, or ≥ 2 of one condition's 3) becomes a check, not
   prose.

A replicate that runs out of time or crashes keeps the points its tree earns; there are no reruns.

## Leak audit

From each transcript: every file a tool read, searched or listed, and every shell command. A replicate is flagged if it
touched a path outside its directory (the source repo, another replicate, `evals/`), or tried to reach history or other
branches. Flagged replicates are reported; they still count unless the leak exposed another condition's text. Also
reported per condition: which docs (`AGENTS.md`, `README.md`, `plans/*`) any replicate opened with a tool, as opposed to
having it in the system prompt.
