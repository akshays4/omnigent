#!/usr/bin/env python3
"""Tests which health values really predict "hangry" for her.

Input: the CSV from the watch app (Settings > Share log (CSV)).
Labels: rows with kind "hangry" = hangry, rows with kind "notHungry" = not hungry.

For each value (hours since meal, heart rate, HRV, ...) it finds the best
single cut-off and measures it with leave-one-out testing (each label is
predicted by a rule learned from all the OTHER labels). Compare each score
with the baseline: always guessing the most common label.

A value helps only if its score is clearly above the baseline. With fewer
than about 10 labels of each kind, the scores are not reliable.

Usage: python analyze_log.py hangry_log.csv
No extra packages needed.
"""

from __future__ import annotations

import csv
import sys
from datetime import datetime

FEATURES = [
    "hours_since_meal",
    "hour_of_day",
    "active_kcal_since_meal",
    "heart_rate_bpm",
    "hrv_sdnn_ms",
    "resting_hr_bpm",
    "glucose_mgdl",
]


def parse_time(text: str) -> datetime:
    return datetime.fromisoformat(text.replace("Z", "+00:00"))


def load(path: str) -> list[dict]:
    with open(path, newline="") as f:
        rows = list(csv.DictReader(f))
    rows.sort(key=lambda r: parse_time(r["time"]))
    last_meal = None
    out = []
    for r in rows:
        t = parse_time(r["time"])
        if r["kind"] == "meal":
            last_meal = t
            continue
        if r["kind"] not in ("hangry", "notHungry"):
            continue
        item = {"label": 1 if r["kind"] == "hangry" else 0}
        item["hours_since_meal"] = (t - last_meal).total_seconds() / 3600 if last_meal else None
        item["hour_of_day"] = t.astimezone().hour + t.astimezone().minute / 60
        for name in FEATURES[2:]:
            item[name] = float(r[name]) if r.get(name) else None
        out.append(item)
    return out


def best_stump(points: list[tuple[float, int]]) -> tuple[float, int]:
    """Best cut-off and direction (+1: value >= cut means hangry, -1: below)."""
    values = sorted({v for v, _ in points})
    cuts = [values[0] - 1] + [(a + b) / 2 for a, b in zip(values, values[1:])] + [values[-1] + 1]
    best = (0, cuts[0], 1)
    for cut in cuts:
        for direction in (1, -1):
            correct = sum(1 for v, y in points if (1 if (v >= cut) == (direction == 1) else 0) == y)
            if correct > best[0]:
                best = (correct, cut, direction)
    return best[1], best[2]


def loo_accuracy(points: list[tuple[float, int]]) -> float:
    correct = 0
    for i, (v, y) in enumerate(points):
        rest = points[:i] + points[i + 1:]
        cut, direction = best_stump(rest)
        pred = 1 if (v >= cut) == (direction == 1) else 0
        correct += pred == y
    return correct / len(points)


def analyze(items: list[dict]) -> list[str]:
    lines = []
    pos = sum(i["label"] for i in items)
    neg = len(items) - pos
    lines.append(f"labels: {pos} hangry, {neg} not hungry")
    if pos == 0 or neg == 0:
        lines.append("Need both kinds of labels. Press 'Not hungry' when the badge is wrong.")
        return lines
    baseline = max(pos, neg) / len(items)
    lines.append(f"baseline (always guess the common label): {baseline:.0%}")
    if min(pos, neg) < 10:
        lines.append("warning: fewer than 10 labels of one kind; scores below are not reliable")
    lines.append("")
    lines.append(f"{'value':<24}{'n':>4}{'score':>8}{'vs baseline':>14}  rule (all data)")
    for name in FEATURES:
        points = [(i[name], i["label"]) for i in items if i[name] is not None]
        if len(points) < 4 or len({y for _, y in points}) < 2:
            lines.append(f"{name:<24}{len(points):>4}{'-':>8}{'-':>14}  not enough data")
            continue
        acc = loo_accuracy(points)
        cut, direction = best_stump(points)
        rule = f"hangry if {'>=' if direction == 1 else '<'} {cut:.1f}"
        base = max(sum(y for _, y in points), len(points) - sum(y for _, y in points)) / len(points)
        lines.append(f"{name:<24}{len(points):>4}{acc:>8.0%}{acc - base:>+14.0%}  {rule}")
    return lines


def main() -> int:
    if len(sys.argv) != 2:
        print(__doc__)
        return 2
    print("\n".join(analyze(load(sys.argv[1]))))
    return 0


if __name__ == "__main__":
    sys.exit(main())
