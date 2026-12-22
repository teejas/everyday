import tempfile
from pathlib import Path
import unittest
from run import summary, search, probe


class RunnerTests(unittest.TestCase):
    def fake(self, body, mode="launch", count=0):
        with tempfile.TemporaryDirectory() as d:
            exe = Path(d) / "Editor"
            exe.write_text("#!/bin/sh\n" + body + "\n")
            exe.chmod(0o755)
            return probe(exe, mode, count)

    def test_percentiles(self):
        s = summary(list(range(100,0,-1)),95)
        self.assertEqual([s[k] for k in ("p50","p95","p99","maximum","status")],
                         [50,95,99,100,"PASS"])
        self.assertEqual(summary([11]*20,10)["status"],"MISS")
        self.assertEqual(summary([1],10)["status"],"SMALL")

    def test_launch_budgets(self):
        self.assertEqual(summary([100]*10 + [150]*10, 150, 100)["status"], "PASS")
        self.assertEqual(summary([101]*20, 150, 100)["status"], "MISS")
        self.assertEqual(summary([100]*18 + [151]*2, 150, 100)["status"], "MISS")
        self.assertEqual(summary([200]*20, 200)["status"], "PASS")
        self.assertEqual(summary([201], 200)["status"], "SMALL")

    def test_pipe(self):
        r = self.fake("echo READY 100 200 300; echo PROBE 300000")
        self.assertEqual(r["first_key_ms"],.3)
        self.assertEqual(r["window_ms"],.0001)
        self.assertGreater(r["external_ms"],0)

    def test_missing_probe(self):
        with self.assertRaises(RuntimeError):
            self.fake("echo READY 100 200 300")

    def test_crash(self):
        with self.assertRaises(RuntimeError):
            self.fake("exit 2")

    def test_short_batch(self):
        with self.assertRaises(RuntimeError):
            self.fake("echo READY 100 200 300; echo SAMPLES 10", "typing", 2)

    def test_samples(self):
        r = self.fake("echo READY 100 200 300; echo SAMPLES 21 32", "typing", 2)
        self.assertEqual(r["samples"],[21,32])

    def test_search(self):
        rows = search(50,100)
        self.assertEqual(len(rows),50)
        self.assertEqual(len({r["kind"] for r in rows}),5)
