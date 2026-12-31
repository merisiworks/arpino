#!/usr/bin/python3 -I
"""Inspect the exact public payload before signing it. Requires Python 3.14+."""
import gzip
import hashlib
import os
from pathlib import Path
import re
import subprocess
import sys
import tarfile
import tempfile

ROOT = Path(__file__).resolve().parents[2]
PROFILE = "config-v1.linux.default.json"
PROGRAMS = {"arpino", "arpino-settings"}
NOTICES = {"LICENSE", "SWIFT_LICENSE.txt", "THIRD_PARTY_LICENSES.md", "WAYLAND_NOTICES.txt"}
SIZES = (16, 32, 128, 256, 512)
BUNDLE = ({"install.sh", "uninstall.sh", "SHA256SUMS", "README.md"} | NOTICES |
          {f"build/{f}" for f in PROGRAMS | {PROFILE}} |
          {f"scripts/linux/{f}.sh" for f in ("install", "uninstall", "installed-files")} |
          {f"Icons/icon_{n}x{n}.png" for n in SIZES})
PACKAGE = ({".PKGINFO", ".BUILDINFO", ".MTREE", "usr/bin/arpino",
            "usr/share/doc/arpino/README.md", "usr/share/applications/works.merisi.arpino.desktop"} |
           {f"usr/lib/arpino/{f}" for f in PROGRAMS | {PROFILE}} |
           {f"usr/share/licenses/arpino/{f}" for f in NOTICES} |
           {f"usr/share/icons/hicolor/{n}x{n}/apps/works.merisi.arpino.png" for n in SIZES})


def require(condition, message):
    if not condition:
        raise SystemExit("Release rejected. " + message)


def inspect_binary(data, name):
    with tempfile.NamedTemporaryFile() as executable:
        executable.write(data)
        executable.flush()
        report = subprocess.check_output(
            ["readelf", "-WhSdV", executable.name], env={**os.environ, "LC_ALL": "C"}, text=True)
    require("X86-64" in report and "Position-Independent Executable" in report, f"Unexpected ELF type in {name}")
    require(".debug_" not in report and ".symtab" not in report, f"Unstripped executable {name}")
    paths = re.findall(r"\((?:RUNPATH|RPATH)\).*?\[(.*?)\]", report)
    require(all(path == "$ORIGIN" for path in paths), f"Unexpected library search path in {name}")
    for family, floor in (("GLIBC", (2, 44)), ("Qt", (6, 12))):
        versions = re.findall(rf"Name: {family}_(\d+)\.(\d+)", report)
        require(all((int(a), int(b)) <= floor for a, b in versions),
                f"Review {family} minimum version in PKGBUILD.in and the guide before shipping {name}")


def inspect_content(data, name):
    # The Swift toolchain embeds this upstream path even after stripping.
    for match in re.finditer(rb"/(?:Users|home)/", data):
        require(data.startswith((b"/home/build-user/swift-experimental-string-processing/",
                                 b"/home/build-user/swift/lib/Demangling/Demangler.cpp"), match.start()),
                f"Unexpected home directory in {name}")
    for location in (ROOT, Path.home(), os.environ.get("ARPINO_BUILD_DIR")):
        if not location or len(str(location)) <= 4:
            continue
        require(os.fsencode(location) not in data, f"Local path in {name}")
    require(not re.search(rb"-----BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY(?: BLOCK)?-----|"
                          rb"(?:gh[pors]_|github_pat_)[A-Za-z0-9_]{30,}", data),
            f"Possible credential in {name}")
    if name.endswith(".png"):
        require(data[:8] == b"\x89PNG\r\n\x1a\n", f"Invalid icon {name}")
        pos = 8
        while pos + 12 <= len(data):
            require(data[pos+4:pos+8] in (b"IHDR", b"IDAT", b"IEND"), f"Review metadata in {name}")
            pos += 12 + int.from_bytes(data[pos:pos+4], "big")
        require(pos == len(data) and data[-8:-4] == b"IEND", f"Invalid icon length in {name}")


def inspect(path, expected, prefix=""):
    files = {}
    seen = set()
    folders = {str(p) for f in expected for p in Path(prefix + f).parents if str(p) != "."}
    with tarfile.open(path, mode="r:*") as archive:
        for m in archive:
            require(m.name not in seen, "Repeated archive member")
            seen.add(m.name)
            require(m.uid == m.gid == 0 and not (m.uname or m.gname or m.pax_headers), "Unexpected owner or metadata")
            if m.isdir():
                require(m.name in folders and m.mode == 0o755, "Unexpected directory or permissions")
                continue
            require(m.name.startswith(prefix) and m.name[len(prefix):] in expected, "Unexpected file")
            name = m.name[len(prefix):]
            if name == "usr/bin/arpino":
                require(m.issym() and m.linkname == "../lib/arpino/arpino", "Wrong launcher target")
                files[name] = None
                continue
            require(m.isfile() and m.mode in (0o644, 0o755), f"Unsafe member {name}")
            data = archive.extractfile(m).read()
            if name == ".MTREE":
                data = gzip.decompress(data)
            inspect_content(data, name)
            if Path(name).name in PROGRAMS:
                require(m.mode == 0o755, f"Cannot launch {name}")
                inspect_binary(data, name)
            if name.endswith("/" + PROFILE):
                require(data == (ROOT / "platforms/linux/Sources/ArpinoLinux/Resources" / PROFILE).read_bytes(),
                        "The package must contain the unmodified default profile")
            if name in {"README.md", "usr/share/doc/arpino/README.md"}:
                require(data == (ROOT / "platforms/linux/README.md").read_bytes(),
                        "Installer guide does not match this checkout")
            if name.startswith("scripts/linux/"):
                require(data == (ROOT / name).read_bytes(), f"Installer source mismatch in {name}")
            if name == ".BUILDINFO":
                require(all(line in data.splitlines() for line in (
                    b"packager = Merisi Works", b"builddir = /build", b"startdir = /build")),
                        "Unexpected builder identity or build directory")
            files[name] = hashlib.sha256(data).digest()
    require(files.keys() == expected, f"Missing files in {path.name}")
    return files


def main():
    if len(sys.argv) != 3:
        raise SystemExit("Usage: check-release.py BUNDLE.tar.zst PACKAGE.pkg.tar.zst")
    bundle, package = map(Path, sys.argv[1:])
    suffix = re.fullmatch(r"arpino-(\d+\.\d+\.\d+)-linux-x86_64\.tar\.zst", bundle.name)
    recipe = (ROOT / "platforms/linux/arch/PKGBUILD.in").read_text()
    revisions = re.findall(r"^pkgrel=([1-9][0-9]*)$", recipe, re.MULTILINE)
    require(len(revisions) == 1, "Invalid Arch package revision")
    require(suffix and package.name == f"arpino-{suffix[1]}-{revisions[0]}-x86_64.pkg.tar.zst",
            "Unexpected file names")
    user = inspect(bundle, BUNDLE, bundle.name.removesuffix(".tar.zst") + "/")
    system = inspect(package, PACKAGE)
    for name in PROGRAMS | {PROFILE}:
        require(user[f"build/{name}"] == system[f"usr/lib/arpino/{name}"], f"Different copies of {name}")
    print("PASS   Release contents, ownership, profile, icons, library requirements and local path checks")


if __name__ == "__main__":
    main()
