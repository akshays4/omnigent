"""Checks analyze_log.py on synthetic data. Run: python -m unittest -v (in tools/)."""

import csv
import random
import tempfile
import unittest
from datetime import datetime, timedelta, timezone

import analyze_log

HEADER = ["time", "kind", "meal_size", "source", "predicted_hangry_at", "heart_rate_bpm",
          "hrv_sdnn_ms", "resting_hr_bpm", "active_kcal_since_meal", "glucose_mgdl"]


def write_log(rows):
    f = tempfile.NamedTemporaryFile("w", suffix=".csv", delete=False, newline="")
    w = csv.writer(f)
    w.writerow(HEADER)
    for r in rows:
        w.writerow(r)
    f.close()
    return f.name


class AnalyzeTest(unittest.TestCase):
    def test_time_since_meal_is_found_and_noise_is_not(self):
        rnd = random.Random(1)
        rows = []
        t = datetime(2026, 1, 1, 8, tzinfo=timezone.utc)
        for _ in range(30):
            rows.append([t.isoformat().replace("+00:00", "Z"), "meal", "meal", "watch"] + [""] * 6)
            # Not hungry at 1-2 h, hangry at 3.5-4.5 h. Heart rate is pure noise.
            nh = t + timedelta(hours=rnd.uniform(1, 2))
            hg = t + timedelta(hours=rnd.uniform(3.5, 4.5))
            rows.append([nh.isoformat().replace("+00:00", "Z"), "notHungry", "", "watch", "",
                         f"{rnd.gauss(70, 5):.1f}", "", "", "", ""])
            rows.append([hg.isoformat().replace("+00:00", "Z"), "hangry", "", "watch", "",
                         f"{rnd.gauss(70, 5):.1f}", "", "", "", ""])
            t += timedelta(hours=6)
        items = analyze_log.load(write_log(rows))
        self.assertEqual(len(items), 60)
        hours = [(i["hours_since_meal"], i["label"]) for i in items]
        self.assertEqual(analyze_log.loo_accuracy(hours), 1.0)
        hr = [(i["heart_rate_bpm"], i["label"]) for i in items]
        self.assertLess(analyze_log.loo_accuracy(hr), 0.75)  # noise stays near chance
        text = "\n".join(analyze_log.analyze(items))
        self.assertIn("labels: 30 hangry, 30 not hungry", text)
        self.assertIn("hours_since_meal", text)

    def test_header_matches_watch_app(self):
        import pathlib
        swift = (pathlib.Path(__file__).resolve().parent.parent / "watch" / "Shared" / "Personalizer.swift").read_text()
        self.assertIn('"' + ",".join(HEADER) + '"', swift)

    def test_needs_both_labels(self):
        rows = [["2026-01-01T08:00:00Z", "meal", "meal", "watch"] + [""] * 6,
                ["2026-01-01T12:00:00Z", "hangry", "", "watch"] + [""] * 6]
        text = "\n".join(analyze_log.analyze(analyze_log.load(write_log(rows))))
        self.assertIn("Need both kinds of labels", text)


if __name__ == "__main__":
    unittest.main()
