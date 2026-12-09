#!/usr/bin/env python3
# How accurate are the round-start win chances (RatingSystem.winChance in ratings.as)?
# Reads the site database read-only: rounds.win_chance is alpha's pre-round chance, and
# round_players.mu_before/sigma_before let it recompute that chance for any RATING_BETA.
#
# Usage: scripts/prediction-accuracy.py [path/to/jca.db]   (default ~/jca-data/jca.db)
# Prints overall scores, calibration bands and team sizes, then refits RATING_BETA.
# The refit is static: it reuses ratings that were learnt with the old beta.
import math
import os
import sqlite3
import sys
from collections import defaultdict

DB = sys.argv[1] if len(sys.argv) > 1 else os.path.expanduser("~/jca-data/jca.db")
RATING_MU = 25.0
TAU = RATING_MU / 300.0
NEW_SIGMA = RATING_MU / 3.0
CURRENT_BETA = RATING_MU / 4.0  # keep in step with ratings.as

db = sqlite3.connect(f"file:{DB}?mode=ro", uri=True)
rounds = defaultdict(lambda: {"pl": []})
for rid, winner, rated, base, wc, team, mu, sig in db.execute(
    """SELECT r.id, r.winner, r.rated, r.baseline, r.win_chance, rp.team, rp.mu_before, rp.sigma_before
       FROM rounds r JOIN round_players rp ON rp.round_id = r.id
       WHERE r.win_chance IS NOT NULL AND r.winner != -1"""
):
    d = rounds[rid]
    d.update(y=1 if winner == 2 else 0, rated=rated, p=wc)
    d["pl"].append((team, mu if mu is not None else base, sig * sig + TAU * TAU if sig is not None else NEW_SIGMA**2))

R = []
for d in rounds.values():
    na = sum(1 for t, *_ in d["pl"] if t == 2)
    nb = len(d["pl"]) - na
    dm = sum(m if t == 2 else -m for t, m, _ in d["pl"])
    ss = sum(s for *_, s in d["pl"])
    R.append(dict(y=d["y"], p=d["p"], rated=d["rated"], na=na, nb=nb, dm=dm, ss=ss))


def chance(r, beta):
    return 1 / (1 + math.exp(-r["dm"] / math.sqrt(r["ss"] + 2 * beta * beta)))


def logloss(S, f):
    return -sum(r["y"] * math.log(f(r)) + (1 - r["y"]) * math.log(1 - f(r)) for r in S) / len(S)


def report(S, label):
    if not S:
        return
    S = [r for r in S if abs(r["p"] - 0.5) > 1e-9]
    won = sum((r["p"] > 0.5) == (r["y"] == 1) for r in S) / len(S)
    exp = sum(max(r["p"], 1 - r["p"]) for r in S) / len(S)
    brier = sum((r["p"] - r["y"]) ** 2 for r in S) / len(S)
    print(f"{label:22s} n={len(S):5d}  favourite won {won*100:5.1f}%  predicted {exp*100:5.1f}%  "
          f"brier {brier:.4f}  logloss {logloss(S, lambda r: r['p']):.4f}")


print(f"{DB}: draws left out; a 50/50 guess scores brier 0.25, logloss 0.6931\n")
report(R, "all")
report([r for r in R if r["rated"]], "rated")

print("\nfavourite's predicted chance vs how often they won:")
for lo in range(50, 100, 5):
    S = [r for r in R if lo <= max(r["p"], 1 - r["p"]) * 100 < lo + 5 + (lo == 95)]
    if S:
        pred = sum(max(r["p"], 1 - r["p"]) for r in S) / len(S)
        won = sum(r["y"] if r["p"] >= 0.5 else 1 - r["y"] for r in S) / len(S)
        ci = 196 * math.sqrt(won * (1 - won) / len(S))
        print(f"  {lo:2d}-{lo+5:3d}%  n={len(S):5d}  predicted {pred*100:5.1f}%  won {won*100:5.1f}% (±{ci:.1f})")

print("\nby team sizes:")
sizes = defaultdict(list)
for r in R:
    sizes[f"{min(r['na'], r['nb'])}v{max(r['na'], r['nb'])}"].append(r)
for k in sorted(sizes, key=lambda k: -len(sizes[k]))[:12]:
    report(sizes[k], k)

print("\nRATING_BETA refit on the same rounds (lower logloss is better):")
for label, S in (("all", R), ("rated", [r for r in R if r["rated"]])):
    best = min((logloss(S, lambda r: chance(r, b / 10)), b / 10) for b in range(30, 121))
    print(f"  {label:6s} now ({CURRENT_BETA:.2f}) {logloss(S, lambda r: chance(r, CURRENT_BETA)):.4f}, "
          f"old default ({RATING_MU/6:.2f}) {logloss(S, lambda r: chance(r, RATING_MU/6)):.4f}, "
          f"best {best[1]:.1f} {best[0]:.4f}")
