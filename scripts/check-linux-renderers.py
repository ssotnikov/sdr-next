"""Run the desktop Qt Quick matrix on a Linux session with X11 and Wayland."""
import argparse
import os
from pathlib import Path
import re
import subprocess


def run(binary, folder, platform, renderer):
    env = os.environ.copy()
    for name in ("SDR_TEST_AUDIO_OUTPUT", "SDR_TEST_HACKRF", "SDR_TEST_APPEARANCE_DIR",
                 "QT_QUICK_BACKEND", "QSG_RHI_BACKEND"):
        env.pop(name, None)
    env.update(QT_QPA_PLATFORM=platform, QT_SCALE_FACTOR="1.5", QSG_INFO="1")
    env["QT_QUICK_BACKEND" if renderer == "software" else "QSG_RHI_BACKEND"] = renderer
    log = folder / f"{platform}-{renderer}.log"
    tests = ["appearance_during_rx", "screen_scale", "slow_gui_preserves_rx_and_fresh_fft"]
    with log.open("xb") as output:
        try:
            result = subprocess.run([binary, *(f"ReceiverWindow::test_{name}" for name in tests)],
                                    env=env, stdout=output, stderr=subprocess.STDOUT, timeout=90)
        except subprocess.TimeoutExpired:
            print(log, "timeout")
            return False
    text = log.read_text(errors="replace")
    backend = "Loading backend software" if renderer == "software" else "Creating QRhi with backend OpenGL"
    required = [backend, f"Window platform {platform}", "Window DPR 1.5 capture"]
    passed = re.findall(r"^PASS\s+:\s+\S+::test_(\w+)\((\w*)\)", text, re.MULTILINE)
    cases = [(tests[0], ""), (tests[1], "")]
    cases.extend((tests[2], f"{ms}ms") for ms in (100, 250, 500, 600, 1000, 2000, 5000))
    missing = [marker for marker in required if marker not in text]
    missing.extend(name + tag for name, tag in cases if (name, tag) not in passed)
    print(log, "exit", result.returncode, "missing", missing, flush=True)
    return result.returncode == 0 and not missing


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("folder", type=Path, help="New directory for the four logs")
    args = parser.parse_args()
    args.folder.mkdir(parents=True, exist_ok=False)
    results = [run(args.binary.resolve(), args.folder, platform, renderer)
               for platform in ("xcb", "wayland") for renderer in ("software", "opengl")]
    raise SystemExit(0 if all(results) else 1)
