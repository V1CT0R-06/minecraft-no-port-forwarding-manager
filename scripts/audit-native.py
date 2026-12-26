#!/usr/bin/env python3
"""Read installed JARs (including nested JARs) in place for native payloads."""

import argparse
import io
from pathlib import Path
import re
import sys
import zipfile


NATIVE_SUFFIX = re.compile(r"\.(?:so(?:\.\d+)*|dll|dylib|jnilib|exe|node|a|lib)$", re.I)
ARCHIVE_SUFFIXES = {".jar", ".zip"}
ELF_MACHINES = {3: "x86", 40: "ARM32", 62: "x86-64", 183: "AArch64", 243: "RISC-V"}
MAX_NESTED_BYTES = 128 * 1024 * 1024
MAX_NESTED_DEPTH = 6


def native_type(name, header):
    if header.startswith(b"\x7fELF") and len(header) >= 20:
        endian = "big" if header[5] == 2 else "little"
        machine = int.from_bytes(header[18:20], endian)
        return f"ELF {ELF_MACHINES.get(machine, machine)}"
    if header.startswith(b"MZ") and NATIVE_SUFFIX.search(name):
        return "Windows executable or library"
    if header[:4] in (b"\xfe\xed\xfa\xce", b"\xce\xfa\xed\xfe", b"\xfe\xed\xfa\xcf", b"\xcf\xfa\xed\xfe"):
        return "Mach-O"
    if header.startswith(b"!<arch>\n"):
        return "native archive"
    if NATIVE_SUFFIX.search(name):
        return "native filename (format unconfirmed)"
    return None


class Audit:
    def __init__(self):
        self.archives = 0
        self.natives = 0
        self.incomplete = 0

    def flag(self, location, message):
        self.incomplete += 1
        print(f"INCOMPLETE {location}: {message}", file=sys.stderr)

    def payload(self, location, name, header):
        kind = native_type(name, header)
        if kind:
            self.natives += 1
            print(f"{kind}\t{location}")

    def archive(self, source, location, depth=0):
        self.archives += 1
        try:
            with zipfile.ZipFile(source) as archive:
                for member in archive.infolist():
                    if member.is_dir() or not member.file_size:
                        continue
                    nested_location = f"{location}!/{member.filename}"
                    with archive.open(member) as stream:
                        header = stream.read(20)
                        self.payload(nested_location, member.filename, header)
                        if not header.startswith(b"PK\x03\x04"):
                            continue
                        if depth >= MAX_NESTED_DEPTH or member.file_size > MAX_NESTED_BYTES:
                            self.flag(nested_location, "nested archive exceeds scan limits")
                            continue
                        self.archive(io.BytesIO(header + stream.read()), nested_location, depth + 1)
        except (OSError, ValueError, RuntimeError, NotImplementedError, zipfile.BadZipFile) as exc:
            self.flag(location, exc)

    def path(self, path):
        if path.suffix.lower() in ARCHIVE_SUFFIXES:
            self.archive(path, path.name)
        else:
            with path.open("rb") as stream:
                self.payload(path.name, path.name, stream.read(20))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("paths", nargs="+", type=Path, help="JAR files or directories such as mods or libraries")
    args = parser.parse_args()
    audit = Audit()
    for path in args.paths:
        print(f"Scanning {path}", flush=True)
        if path.is_dir():
            for candidate in sorted(path.rglob("*")):
                if candidate.is_file():
                    audit.path(candidate)
        elif path.is_file():
            audit.path(path)
        else:
            audit.flag(path, "path unavailable")
    print(f"Archives scanned: {audit.archives}; native payloads: {audit.natives}; incomplete: {audit.incomplete}")
    return int(audit.incomplete > 0)


if __name__ == "__main__":
    sys.exit(main())
