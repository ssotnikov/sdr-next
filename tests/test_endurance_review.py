import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


REVIEW = Path(__file__).resolve().parents[1] / "scripts/review-endurance.py"


class ReviewTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        (self.root / "session").mkdir()
        self.status = dict(gaps=0, overflows=0, audioDrops=0, audioUnderruns=0,
                           audioBackendUnderruns=0, rate=2400000, running=True,
                           recording=True, error="")
        self.row = dict(status=self.status, ac_line_status=1, elapsed_seconds=1,
                        spectrum_interval_seconds=1, presented_spectrum_fps=15,
                        working_set_mib=512, private_mib=512)
        self.summary = dict(state="duration_completed", elapsed_seconds=2, error="",
                            requested_seconds=2, ac_lost=False, last_streaming_status=self.status,
                            cpu_average_percent_total=50, ram_max_mib=512,
                            minimum_interval_presented_spectrum_fps=15)
        self.save("process.json", dict(state="exited", exit_code=0))
        self.prepare()

    def save(self, name, data):
        (self.root / name).write_text(json.dumps(data), encoding="utf-8")

    def prepare(self, seconds=2):
        self.save("environment.json", dict(requested_seconds=seconds))
        self.summary.update(requested_seconds=seconds, elapsed_seconds=seconds)
        self.save("session/summary.json", self.summary)
        self.write_rows(self.row, dict(self.row, elapsed_seconds=seconds,
                                       spectrum_interval_seconds=seconds-1))

    def write_rows(self, *rows):
        (self.root / "session/metrics.jsonl").write_text(
            "".join(json.dumps(row) + "\n" for row in rows), encoding="utf-8")

    def check_review(self, code):
        run = subprocess.run([sys.executable, str(REVIEW), str(self.root)],
                             capture_output=True, text=True)
        self.assertEqual(run.returncode, code, run.stdout + run.stderr)
        result = json.loads(run.stdout)
        self.assertEqual(result["exit_code"], code)
        self.assertEqual(result["full_acceptance"], "not_evaluated")
        return result

    def test_short_profile(self):
        self.row["presented_spectrum_fps"] = 0
        self.prepare()
        self.assertTrue(self.check_review(0)["duration_completed"])

    def test_transient_loss_is_not_erased_by_last_row(self):
        self.write_rows(dict(self.row, status=dict(self.status, audioDrops=8)),
                        dict(self.row, elapsed_seconds=2))
        result = self.check_review(1)
        self.assertEqual(result["max_counters"]["audioDrops"], 8)
        self.assertEqual(result["process_exit_code"], 0)

    def test_interrupted(self):
        self.summary["state"] = "interrupted"
        self.prepare()
        self.assertFalse(self.check_review(1)["duration_completed"])

    def test_process_failure(self):
        self.save("process.json", dict(state="exited", exit_code=3))
        self.assertEqual(self.check_review(1)["process_exit_code"], 3)

    def test_incomplete(self):
        self.write_rows(self.row)
        self.check_review(2)
        self.prepare()
        self.write_rows(dict(self.row, elapsed_seconds=2))
        self.check_review(2)
        path = self.root / "session/summary.json"
        path.write_text("{", encoding="utf-8")
        self.check_review(2)
        path.unlink()
        self.check_review(2)

    def test_long_profile_limits(self):
        self.prepare(28800)
        self.check_review(0)
        self.row.update(presented_spectrum_fps=14, private_mib=513)
        self.summary["cpu_average_percent_total"] = 51
        self.prepare(28800)
        self.assertEqual(self.check_review(1)["violations"], ["cpu", "ram", "spectrum_fps"])

    def test_exposure_breakdown_keeps_raw_long_run_limit(self):
        self.row.update(window_exposure_changes=0, window_exposed=True)
        for seconds, code in [(2, 0), (28800, 1)]:
            self.prepare(seconds)
            self.write_rows(dict(self.row, window_exposure_changes=2, presented_spectrum_fps=10,
                                 restore_to_fresh_ms=52), dict(self.row, elapsed_seconds=seconds,
                                                             spectrum_interval_seconds=seconds-1))
            report = self.check_review(code)
            self.assertEqual(report["spectrum_intervals"]["transition"]["below_15"], 1)
            self.assertEqual(report["spectrum_intervals"]["exposed"]["below_15"], 0)
            self.assertEqual(report["max_restore_to_fresh_ms"], 52)
            if code:
                self.assertEqual(report["violations"], ["spectrum_fps"])

    def test_invalid_counter(self):
        self.status["audioDrops"] = False
        self.prepare()
        self.check_review(2)


if __name__ == "__main__":
    unittest.main()
