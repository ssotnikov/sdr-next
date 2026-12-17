"""Check the real libusb IOCP thread in a fresh process for each scheduling mode."""
import ctypes
import os
from pathlib import Path
import re
import subprocess
import sys


def probe(path):
    usb = ctypes.WinDLL(str(path.resolve()))
    context = ctypes.c_void_p()
    status = usb.libusb_init_context(ctypes.byref(context), None, 0)
    if status:
        raise RuntimeError(f"libusb_init_context failed: {status}")
    usb.libusb_exit(context)


def check(path, mode):
    env = os.environ.copy()
    if mode is None:
        env.pop("SDR_IOCP_MODE", None)
    else:
        env["SDR_IOCP_MODE"] = mode
    run = subprocess.run([sys.executable, __file__, str(path), "--probe"], env=env,
                         capture_output=True, timeout=15, check=True)
    records = re.findall(rb"SDR_IOCP mode=(.) tid=\d+ ok=1 initial=(-?\d+) current=(-?\d+) error=0",
                         run.stderr)
    expected = b"B" if mode in (None, "B") else b"A"
    if len(records) != 1 or records[0][0] != expected:
        raise RuntimeError(f"mode {mode}: {run.stderr!r}")
    _, initial, current = records[0]
    if int(current) != (1 if expected == b"B" else int(initial)):
        raise RuntimeError(f"priority mismatch: {records}")
    print(mode, initial, current)


if __name__ == "__main__":
    dll = Path(sys.argv[1])
    if "--probe" in sys.argv:
        probe(dll)
    else:
        for value in (None, "A", "B", "invalid"):
            check(dll, value)
