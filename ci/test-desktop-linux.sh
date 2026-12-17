#!/bin/sh
# The CI container provides an isolated PulseAudio server for GUI RX tests.
# Drop DAC_OVERRIDE and DAC_READ_SEARCH at docker run so permission tests are real.
set -eu
export LANG=C.UTF-8 LC_ALL=C.UTF-8

build_dir=${1:-build/gui}

pulseaudio --system --daemonize=yes --disallow-exit --exit-idle-time=-1 -n \
    --load="module-native-protocol-unix socket=/tmp/sdr-ci-pulse auth-anonymous=1" \
    --load="module-null-sink sink_name=sdr_ci rate=48000 sink_properties=device.description=SDR_CI_Output"
export PULSE_SERVER=unix:/tmp/sdr-ci-pulse
pactl set-default-sink sdr_ci
pactl get-default-sink
pactl list short sinks

cmake -S . -B "$build_dir" -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build "$build_dir" --parallel 2
unset SDR_TEST_AUDIO_OUTPUT SDR_TEST_AUDIO_OUTPUT_NAME SDR_TEST_HACKRF
ctest --test-dir "$build_dir" --output-on-failure
# An idle null sink schedules up to two seconds ahead. Keep its virtual clock
# running at low latency across Qt's close/reopen tests.
pacat --playback --device=sdr_ci --latency-msec=20 --process-time-msec=10 \
    --rate=48000 --channels=2 --format=s16le /dev/zero &
pulse_clock_pid=$!
trap 'kill "$pulse_clock_pid" 2>/dev/null || true; wait "$pulse_clock_pid" 2>/dev/null || true' EXIT
python3 - <<'PY'
import json
import subprocess
import time

deadline = time.monotonic() + 8
while time.monotonic() < deadline:
    sinks = json.loads(subprocess.check_output(["pactl", "--format=json", "list", "sinks"]))
    matches = [sink for sink in sinks if sink["name"] == "sdr_ci"]
    if len(matches) == 1:
        sink = matches[0]
        latency = sink["latency"]
        if sink["state"] == "RUNNING" and max(latency.values()) <= 20000:
            print("CI null sink ready:", latency, flush=True)
            break
    time.sleep(0.1)
else:
    raise SystemExit("CI null sink did not reach its low-latency running state")
PY
SDR_TEST_AUDIO_OUTPUT=1 SDR_TEST_AUDIO_OUTPUT_NAME=SDR_CI_Output \
    ctest --test-dir "$build_dir" -R '^qml$' --output-on-failure
xvfb-run -a "$build_dir/bin/sdr_app" --smoke-test
