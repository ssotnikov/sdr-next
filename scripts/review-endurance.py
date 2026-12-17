"""Read a Windows endurance run without modifying its evidence."""
import argparse
import json
import math
from pathlib import Path


def number(data, key):
    value = data[key]
    if type(value) not in (int, float) or not math.isfinite(value) or value < 0:
        raise ValueError(f"invalid {key}")
    return value


def load(path):
    return json.loads(path.read_text(encoding="utf-8-sig"))


def review(root):
    session = root / "session"
    failures = set()
    counters = dict.fromkeys(("gaps", "overflows", "audioDrops", "audioUnderruns",
                              "audioBackendUnderruns"), 0)
    result = {"full_acceptance": "not_evaluated", "duration_completed": None,
              "unverified": ["physical_audio_latency", "ui_input_latency", "wav_integrity"],
              "max_counters": counters, "rows": 0}

    def check_status(status):
        for key in counters:
            value = number(status, key)
            if type(value) is not int:
                raise ValueError(f"invalid counter {key}")
            counters[key] = max(counters[key], value)
            if value:
                failures.add(key)
        if status["running"] is not True or status["recording"] is not True or status["error"]:
            failures.add("stream_or_recording")
        if number(status, "rate") != 2400000:
            failures.add("rate")

    try:
        process = load(root / "process.json")
        if process["state"] != "exited" or type(process["exit_code"]) is not int:
            raise ValueError("no final process exit code")
        result["process_exit_code"] = process["exit_code"]
        if process["exit_code"]:
            failures.add("process")
        seconds = number(load(root / "environment.json"), "requested_seconds")
        if not 1 <= seconds <= 28800:
            raise ValueError("unsupported duration")
        long_run = seconds == 28800
        result["profile"] = "8h" if long_run else "diagnostic"
        summary = load(session / "summary.json")
        if number(summary, "requested_seconds") != seconds:
            raise ValueError("duration mismatch")
        elapsed = number(summary, "elapsed_seconds")
        result["duration_completed"] = summary["state"] == "duration_completed" and elapsed >= seconds
        if not result["duration_completed"] or summary["error"]:
            failures.add("run")
        if summary["ac_lost"] is not False:
            failures.add("power")
        previous = 0
        with (session / "metrics.jsonl").open(encoding="utf-8-sig") as metrics:
            for line in metrics:
                row = json.loads(line)
                time = number(row, "elapsed_seconds")
                # The two Qt clocks are sampled separately. Check interval coverage,
                # not an assumed fixed number of rows per second.
                interval = number(row, "spectrum_interval_seconds")
                if time <= previous or interval == 0 or abs(time - previous - interval) > 0.01:
                    raise ValueError(f"discontinuous metrics at row {result['rows'] + 1}")
                previous = time
                result["rows"] += 1
                check_status(row["status"])
                if number(row, "ac_line_status") != 1:
                    failures.add("power")
                # End-of-interval exposure alone misses a brief minimize/restore.
                if "window_exposure_changes" in row:
                    changes = number(row, "window_exposure_changes")
                    if type(changes) is not int or type(row["window_exposed"]) is not bool:
                        raise ValueError("invalid exposure sample")
                    phase = "transition" if changes else (
                        "exposed" if row["window_exposed"] else "hidden")
                    fps = number(row, "presented_spectrum_fps")
                    group = result.setdefault("spectrum_intervals", {}).setdefault(
                        phase, {"count": 0, "below_15": 0, "minimum_fps": fps})
                    group["count"] += 1
                    group["below_15"] += int(fps < 15)
                    group["minimum_fps"] = min(group["minimum_fps"], fps)
                    if row.get("restore_to_fresh_ms") is not None:
                        result["max_restore_to_fresh_ms"] = max(
                            result.get("max_restore_to_fresh_ms", 0), number(row, "restore_to_fresh_ms"))
                if long_run:
                    if number(row, "presented_spectrum_fps") < 15:
                        failures.add("spectrum_fps")
                    if max(number(row, "working_set_mib"), number(row, "private_mib")) > 512:
                        failures.add("ram")
        if not result["rows"] or previous != elapsed:
            raise ValueError("missing or truncated metrics")
        check_status(summary["last_streaming_status"])
        if long_run:
            if number(summary, "cpu_average_percent_total") > 50:
                failures.add("cpu")
            if number(summary, "ram_max_mib") > 512:
                failures.add("ram")
            if number(summary, "minimum_interval_presented_spectrum_fps") < 15:
                failures.add("spectrum_fps")
    except (OSError, ValueError, KeyError, TypeError, OverflowError) as error:
        result.update(quality="incomplete", error=str(error), exit_code=2)
    else:
        result.update(quality="failed" if failures else "passed_measured_checks",
                      exit_code=int(bool(failures)))
    result["violations"] = sorted(failures)
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("run_directory", type=Path)
    report = review(parser.parse_args().run_directory)
    print(json.dumps(report, indent=2))
    raise SystemExit(report["exit_code"])
