"""Verify frozen preview archives or a new pair of stages against pinned sources."""
import argparse
import csv
import hashlib
import json
from pathlib import Path
import re
import runpy
import subprocess
import tarfile
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
QT = runpy.run_path(str(ROOT / "scripts/collect-qt-notices.py"))
PREFIX = "sdr-next-0.1-preview-20261111-"


def require(condition, message):
    if not condition:
        raise ValueError(message)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def archives(folder, sources_only=False):
    expected = json.loads((ROOT / "ci/preview-20261111.json").read_text(encoding="utf-8"))
    result = {}
    for suffix in ("win64-candidate.zip", "win64-qt-6.10.0-source.tar.gz",
                   "linux-x86_64-portable.tar.gz", "linux-qt-xorg-source.tar.gz",
                   "linux-ubuntu-runtime-source.tar.gz"):
        if sources_only and not suffix.endswith("-source.tar.gz"):
            continue
        path = folder / (PREFIX + suffix)
        with path.open("rb") as stream:
            digest = hashlib.file_digest(stream, "sha256").hexdigest()
        require(digest == expected[path.name], f"Archive mismatch: {path.name}")
        result[suffix] = path
    return result


def unpack(files, temp):
    win = files["win64-candidate.zip"]
    with zipfile.ZipFile(win) as package:
        package.extractall(temp)
    linux = temp / "linux"
    linux.mkdir()
    with tarfile.open(files["linux-x86_64-portable.tar.gz"]) as package:
        for member in package:
            if member.isfile():
                package.extract(member, linux, filter="data")
    return temp / win.stem, linux


def check_manifest(stage):
    manifest = json.loads((stage / "package-manifest.json").read_bytes())
    require(manifest["qt"] == "6.10.0", "Unexpected SDK")
    contents = {p.relative_to(stage).as_posix() for p in stage.rglob("*") if p.is_file()}
    contents.remove("package-manifest.json")
    for row in manifest["files"]:
        name = row["path"].replace("\\", "/")
        contents.remove(name)
        data = (stage / name).read_bytes()
        require(len(data) == row["bytes"] and sha(data) == row["sha256"].lower(), name)
    require(not contents, f"Untracked files: {contents}")
    return len(manifest["files"])


def check_sources(path, stage, windows, temp):
    licenses = stage / "licenses"
    index = licenses / "qt-attributions/index.tsv"
    rows = list(csv.DictReader(index.read_text(encoding="utf-8").splitlines(), delimiter="\t"))
    texts = {name for row in rows for name in row["Texts"].split("; ")}
    refs = {r["Qt source"].split("#")[0] for r in rows}
    refs.update(texts)
    refs.update(["qtmultimedia/.tag", "qtmultimedia/src/3rdparty/tlsf/tlsf.h"])
    source = temp / ("win-src" if windows else "linux-src")
    source.mkdir()
    wanted = {"qt-source/" + ref for ref in refs}
    with tarfile.open(path) as archive:
        for item in archive:
            name = item.name.removeprefix("./")
            if item.isfile() and (name in {"dependencies.lock.json", "binary-to-source-spdx.tsv"}
                                  or name.startswith("ubuntu-xorg-source/")
                                  or name in wanted):
                archive.extract(item, source, filter="data")
    lock = json.loads((source / "dependencies.lock.json").read_bytes())["qt"]
    current = json.loads((ROOT / "dependencies.lock.json").read_bytes())["qt"]
    require(lock["version"] == "6.10.0" and lock["modules"] == current["modules"], "Qt lock")
    if windows:
        mapping = (source / "binary-to-source-spdx.tsv").read_text(encoding="utf-8-sig")
        records = list(csv.DictReader(mapping.splitlines(), delimiter="\t"))
        for row in records:
            name = row["Package path"]
            require("LGPL-3.0" in row["SPDX license"] and
                    sha((stage / name).read_bytes()) == row["SHA256"].lower(), name)
        require(len({r["Package path"] for r in records}) == 86, "Qt DLL coverage")
    else:
        verify_sums(source / "ubuntu-xorg-source", 10)
        for name in ("libx11", "libxcb", "xcb-util"):
            require((licenses / f"linux-qt/{name}.txt").stat().st_size, name)
    collector = QT["collect_windows_packages" if windows else "collect_linux_packages"]
    owners, packages = collector(stage, lock["version"])
    tika = next((index.parent / "apache-tika").glob("*/NOTICE.txt"))
    notices, expected = QT["collect_notices"]((source / "qt-source").resolve(), lock,
                                             packages, tika, windows)
    require(sorted(tuple(r.values()) for r in rows) == sorted(expected), "Qt attribution index")
    require(texts == set(notices), "Qt text inventory")
    for name, data in notices.items():
        require(data and (index.parent / name).read_bytes() == data, name)
    require(owners == (86 if windows else 106), "Qt owner inventory")
    for row in rows:
        expression = row["License"]
        if "GPL" in expression:
            require(expression in {"FTL OR GPL-2.0-only", "AFL-2.1 OR GPL-2.0-or-later"},
                    f"Review license: {expression}")
    return {"qt_owners": owners, "attributions": len(rows), "texts": len(texts),
            "licenses": sorted({r["License"] for r in rows})}


def verify_sums(folder, count):
    lines = (folder / "SHA256SUMS").read_text().splitlines()
    require(len(lines) == count, str(folder))
    for line in lines:
        digest, name = line.split(maxsplit=1)
        require(sha((folder / "packages" / name).read_bytes()) == digest, name)


def audit_links(stage, windows):
    paths = []
    for path in stage.rglob("*"):
        if path.is_file() and not path.is_symlink():
            with path.open("rb") as stream:
                if stream.read(4).startswith((b"MZ", b"\x7fELF")):
                    paths.append(path)
    bundled_usb = windows and (stage / "libusb-1.0.dll").is_file()
    if bundled_usb:
        kit = stage / "licenses/libusb"
        for name in ("COPYING", "CMakeLists.txt", "iocp.inc", "README.md"):
            require((kit / name).stat().st_size > 0, f"Missing libusb source kit file: {name}")
        require(sha((kit / "libusb-1.0.30.tar.bz2").read_bytes()) ==
                "fea36f34f9156400209595e300840767ab1a385ede1dc7ee893015aea9c6dbaf",
                "Unexpected libusb archive")
    require(len(paths) == (93 + int(bundled_usb) if windows else 117),
            "Review changed binary inventory")
    provided = {p.name.lower() for p in paths} if windows else set()
    imports = {}
    option = "--coff-imports" if windows else "--needed-libs"
    for start in range(0, len(paths), 40):
        batch = paths[start:start + 40]
        output = subprocess.check_output(["llvm-readobj", option, *batch], text=True,
                                         encoding="utf-8")
        blocks = re.split(r"^File: ", output, flags=re.M)[1:]
        require(len(batch) == len(blocks), "Missing binary data")
        for path, block in zip(batch, blocks):
            if windows:
                require("Format: COFF-x86-64" in block, str(path))
                deps = [s.lower() for s in re.findall(r"^  Name: (\S+)", block, re.M)]
            else:
                require("Format: elf64-x86-64" in block, str(path))
                provided.add(QT["field"](block, "LoadName"))
                deps = re.findall(r"^  (\S+)$", block, re.M)
            require(deps or path.name == "libicudata.so.70", f"Missing imports: {path}")
            imports[path.relative_to(stage).as_posix()] = sorted(set(deps))
    external = set().union(*imports.values()) - provided
    for name in external:
        require(not re.search(r"qt6|fftw|avcodec|avformat|avutil|soapy|hackrf|airspy|rtlsdr|libusb",
                              name, re.I), f"Review external dependency: {name}")
    # Freeze reviewed external names, including system libraries and Windows API sets.
    reviewed = ("4a47ecf27f36dd2459f297fd0aeb1051c41fcb2fbecd0701091468b5eba2a641" if windows else
                "eb18f02fa42ac34068c1d98293315c6b0590dd4986f40b6586f936d17679b0fb")
    require(sha("\n".join(sorted(external)).encode()) == reviewed,
            f"Review changed external imports: {sorted(external)}")
    return {"external": sorted(external), "imports": imports}


def audit(folder, temp, stages=None):
    files = archives(folder, sources_only=bool(stages))
    win, linux = stages or unpack(files, temp)
    if stages:
        check_map = runpy.run_path(str(ROOT / "scripts/check-map-notices.py"))["check"]
        for stage in stages:
            check_map(stage)
            for name in ("sdr-settings.json", "frequency-library.json"):
                require(not (stage / ("" if stage == win else "bin") / name).exists(),
                        f"Local data in package: {name}")
            for name in ("THIRD_PARTY_NOTICES.md", "USER_GUIDE.md"):
                origin = ROOT / ("docs" if name == "USER_GUIDE.md" else "") / name
                require((stage / name).read_bytes() == origin.read_bytes(), name)
    with tarfile.open(files["linux-ubuntu-runtime-source.tar.gz"]) as archive:
        archive.extractall(temp, filter="data")
    runtime = temp / "ubuntu-runtime-source"
    verify_sums(runtime, 7)
    require((runtime / "binary-runtime-inventory.tsv").read_bytes() ==
            (linux / "licenses/linux-portable-runtime/inventory.tsv").read_bytes(), "ICU/JPEG")
    report = {"windows_manifest": check_manifest(win)}
    fonts = ROOT / "assets/fonts"
    pinned = re.findall(r"(IBMPlex[\w-]+\.ttf).+?([a-f0-9]{64})",
                        (fonts / "README.md").read_text(encoding="utf-8"))
    require(len(pinned) == 5, "Font inventory")
    for name, digest in pinned:
        require(sha((fonts / name).read_bytes()) == digest, name)
    for platform, stage, source in [("windows", win, "win64-qt-6.10.0-source.tar.gz"),
                                    ("linux", linux, "linux-qt-xorg-source.tar.gz")]:
        for name, origin in [("LICENSE", "LICENSE"), ("licenses/IBM-Plex/OFL.txt", "assets/fonts/OFL.txt"),
                             *[(f"licenses/upstream/qt/{kind}.txt", f"third_party/licenses/qt/{kind}.txt")
                               for kind in ("GPL-3.0-only", "LGPL-3.0-only")]]:
            require((stage / name).read_bytes() == (ROOT / origin).read_bytes(), name)
        notices = (stage / "THIRD_PARTY_NOTICES.md").read_text(encoding="utf-8")
        for term in ("Qt 6.10.0", "LGPLv3", "IBM Plex", "SoapySDR"):
            require(term in notices, term)
        report[platform] = check_sources(files[source], stage, stage == win, temp)
        report[platform].update(audit_links(stage, stage == win))
        if stages:
            report[platform]["sha256"] = {
                name: sha((stage / name).read_bytes()) for name in report[platform]["imports"]
            }
    return report


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    parser.add_argument("--stages", nargs=2, type=Path, metavar=("WINDOWS", "LINUX"),
                        help="Check fresh unpacked packages against the pinned source archives")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as work:
        result = audit(args.folder, Path(work), args.stages)
        print(json.dumps(result, indent=2, sort_keys=True))
