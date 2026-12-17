"""Compare an opt-in Windows window exercise without overriding endurance results."""
import argparse
import json
from pathlib import Path
import re
from statistics import median


def review(folder):
    def load(name):
        return json.loads((folder / name).read_text(encoding="utf-8-sig"))

    metadata = load("environment.json")
    mode = metadata["requested_renderer"]
    if not metadata["exercise_window"] or mode not in ("d3d11", "warp", "software"):
        raise ValueError("Use -ExerciseWindow and an explicit -Renderer")
    log = (folder / "stderr.log").read_text(encoding="utf-8", errors="replace")
    if "QML Connections:" in log:
        raise ValueError("QML signal connection warning")
    matches = re.findall(r"Adapter \d+: '([^']+)'.*\n[^\n]*using this adapter", log)
    adapter = matches[0] if matches else None
    if mode == "software":
        if "Loading backend software" not in log or matches:
            raise ValueError("Software scene graph not confirmed")
    elif not adapter or (mode == "warp") != (adapter == "Microsoft Basic Render Driver"):
        raise ValueError("D3D adapter mismatch")

    with (folder / "session/metrics.jsonl").open(encoding="utf-8-sig") as stream:
        rows = [json.loads(line) for line in stream]
    if len(rows) < 30 or any(r["graphics_api"] != (1 if mode == "software" else 4) for r in rows):
        raise ValueError("Insufficient data or graphics API mismatch")

    def size(row):
        return row["window_width"], row["window_height"]

    stable = rows[21:]
    for previous, current in zip(rows, rows[1:]):
        received = current["plot_frames_received"] - previous["plot_frames_received"]
        published = current["gui_spectra_published"] - previous["gui_spectra_published"]
        if received != published or current["plot_frames_received"] < 0:
            raise ValueError("Main plot delivery mismatch")
    if (size(rows[0]) == size(rows[8]) or any(r["window_exposed"] for r in rows[10:15])
            or not rows[18]["window_exposed"]
            or any(not r["window_exposed"] or size(r) != size(rows[0]) for r in stable)):
        raise ValueError("Resize, minimize or restore not confirmed")
    fps = [r["presented_spectrum_fps"] for r in stable]
    quality = load("quality.json")
    if not quality["duration_completed"] or quality["rows"] != len(rows):
        raise ValueError("Incomplete diagnostic run")
    return {
        "renderer": mode, "adapter": adapter, "rows": len(rows),
        "violations": quality["violations"], "counters": quality["max_counters"],
        "entire_min_fps": min(r["presented_spectrum_fps"] for r in rows),
        "restored_min_fps": min(fps), "restored_median_fps": median(fps),
        "restore_gap_ms": rows[15]["max_fresh_gap_ms"],
        "restored_max_ms": {
            name: max((r[name] for r in stable if r[name] is not None), default=None)
            for name in ("max_fresh_gap_ms", "max_fft_to_swap_ms", "max_fft_to_publish_ms",
                         "max_publish_to_sync_ms", "max_sync_to_swap_ms")
        },
        "restored_skips": {
            stage: rows[-1]["spectra_skipped_before_" + stage]
            - rows[20]["spectra_skipped_before_" + stage] for stage in ("publish", "sync", "swap")
        }
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    result = review(parser.parse_args().folder)
    print(json.dumps(result, indent=2))
    raise SystemExit(int(bool(result["violations"]) or result["restored_min_fps"] < 15))
