"""Check map and satellite notices in an unpacked SDR Next desktop package."""
import argparse
from pathlib import Path


def check(stage):
    notices = (stage / "THIRD_PARTY_NOTICES.md").read_text(encoding="utf-8")
    for term in ("Natural Earth", "satellite.js 5.0.0"):
        if term not in notices:
            raise ValueError(f"Missing {term} in THIRD_PARTY_NOTICES.md")
    source = Path(__file__).resolve().parents[1] / "third_party/licenses/satellite.js.txt"
    shipped = stage / "licenses/upstream/satellite.js.txt"
    if shipped.read_bytes() != source.read_bytes():
        raise ValueError(f"License mismatch: {shipped}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stage", type=Path)
    try:
        check(parser.parse_args().stage)
    except (OSError, ValueError) as error:
        parser.exit(1, f"{error}\n")
