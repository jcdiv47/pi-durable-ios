#!/usr/bin/env python3
"""Joins the blind grades with the condition key and applies the pre-registered prune rule.
Usage: score.py <out-root> <key.tsv>  →  prints the scorecard, writes <out-root>/scorecard.json"""
import json, statistics, sys
from collections import defaultdict

out, keyfile = sys.argv[1:]
audit = json.load(open(f"{out}/audit.json"))
rows = []
for line in open(keyfile):
    rid, task, cond, rep = line.split()
    g = f"{out}/grade/{rid}"
    probes = json.load(open(f"{g}/probes.json"))
    judge = json.load(open(f"{g}/judge.json"))
    binary = {k: v for k, v in probes.items() if not k.startswith("_")}
    if task == "R":
        binary["R8"], binary["R9"] = bool(judge.get("R8")), bool(judge.get("R9"))
    holistic = max(0, min(10, int(judge.get("holistic", 0))))
    a = audit.get(rid, {})
    rows.append({"id": rid, "task": task, "cond": cond, "rep": int(rep), "binary": sum(binary.values()), "holistic": holistic,
                 "score": sum(binary.values()) + holistic, "failed": sorted(k for k, v in binary.items() if not v),
                 "docs_opened": a.get("docs_opened", []), "outside": a.get("outside", []), "history": a.get("history", []),
                 "checks_run": a.get("checks_run", []), "cost": a.get("total_cost_usd"), "turns": a.get("num_turns"),
                 "minutes": round((a.get("duration_ms") or 0) / 60000, 1), "notes": probes.get("_notes", {}), "why": judge.get("why", "")})

med = defaultdict(dict)
for task in "RT":
    for cond in "ABC":
        med[cond][task] = statistics.median(r["score"] for r in rows if r["task"] == task and r["cond"] == cond)
score = {c: (med[c]["R"] + med[c]["T"]) / 2 for c in "ABC"}

# Pre-registered: smallest first; a larger set stays only if it beats the current winner by >= 2.
winner = "B" if score["B"] - score["C"] >= 2 else "C"
step1 = f"B − C = {score['B'] - score['C']:+.1f} → {winner}"
if score["A"] - score[winner] >= 2:
    winner2 = "A"
else:
    winner2 = winner
step2 = f"A − {winner} = {score['A'] - score[winner]:+.1f} → {winner2}"

fails = defaultdict(lambda: defaultdict(int))
for r in rows:
    for f in r["failed"]:
        fails[f][r["cond"]] += 1
recurring = {f: dict(c) for f, c in fails.items() if sum(c.values()) >= 3 or max(c.values()) >= 2}

card = {"rows": rows, "medians": med, "score": score, "steps": [step1, step2], "winner": winner2, "recurring_failures": recurring}
json.dump(card, open(f"{out}/scorecard.json", "w"), indent=1, default=dict)

print("id        task cond rep  bin hol  score  failed                 docs opened            checks run                          cost  min")
for r in sorted(rows, key=lambda r: (r["task"], r["cond"], r["rep"])):
    print(f"{r['id']}  {r['task']}    {r['cond']}    {r['rep']}   {r['binary']:>3} {r['holistic']:>3}  {r['score']:>5}  {','.join(r['failed']) or '-':<22} "
          f"{','.join(r['docs_opened']) or '-':<22} {','.join(r['checks_run']) or '-':<35} {r['cost'] or 0:>5.2f} {r['minutes']:>4}")
print()
for c in "ABC":
    print(f"{c}: R median {med[c]['R']}, T median {med[c]['T']}, score {score[c]}")
print(step1)
print(step2)
print("winner:", winner2)
print("recurring failures:", recurring)
