#!/usr/bin/env python3
"""Archive the scripts embedded in the original public Git release history."""

import argparse
from collections import Counter
import hashlib
import io
import json
from pathlib import Path
import re
import shutil
import struct
import subprocess
import tarfile
import tempfile
import zipfile

from package_release import APP, ARCHIVE, POOL, ROOT

ARCHIVE_PATH = f"dist/{ARCHIVE}"
SCRIPT_NAMES = {
    f"bin/{APP}": ("install.sh", (b"#!/bin/bash\n", b"#!/usr/bin/env bash\n")),
    f"bin/{POOL}": ("vpngate_top20.py", (b"#!/usr/bin/env python3\n",)),
    f"bin/{APP}-install-ip": ("install-ip.sh", (b"#!/usr/bin/env bash\n", b"#!/bin/bash\n")),
}


def git(repo: Path, *args: str) -> bytes:
    return subprocess.check_output(["git", "-C", str(repo), *args])


def elf_rodata(data: bytes) -> bytes:
    if not data.startswith(b"\x7fELF\x02\x01\x01"):
        raise ValueError("expected a little-endian ELF64 wrapper")
    table, = struct.unpack_from("<Q", data, 40)
    entsize, nentries, strindex = struct.unpack_from("<HHH", data, 58)
    if entsize != 64 or strindex >= nentries or table + entsize * nentries > len(data):
        raise ValueError("invalid ELF section table")

    def read_section(index: int) -> tuple[int, bytes]:
        item = table + index * entsize
        name, = struct.unpack_from("<I", data, item)
        offset, size = struct.unpack_from("<QQ", data, item + 24)
        return name, data[offset:offset + size]

    _, names = read_section(strindex)
    for index in range(nentries):
        name, = struct.unpack_from("<I", data, table + index * entsize)
        if names.startswith(b".rodata\0", name):
            return read_section(index)[1]
    raise ValueError("wrapper has no .rodata section")


def decode_wrapper(data: bytes, shebangs: tuple[bytes, ...]) -> bytes:
    # Some older releases embedded CRLF Python verbatim.
    shebangs += tuple(line[:-1] + b"\r\n" for line in shebangs)
    if data.startswith(shebangs):
        return data
    rodata = elf_rodata(data)
    candidates = []
    # The historical wrappers have a short constant header, followed by the full script.
    for start in range(min(512, len(rodata) - 2)):
        key = rodata[start] ^ ord("#")
        if (rodata[start + 1] ^ key, rodata[start + 2] ^ key) != (ord("!"), ord("/")):
            continue
        text = bytes(value ^ key for value in rodata[start:])
        if text.startswith(shebangs) and b"\0" not in text and text.endswith(b"\n"):
            text.decode("utf-8")
            candidates.append(text)
    if len(candidates) != 1:
        raise ValueError(f"expected one embedded script, found {len(candidates)}")
    return candidates[0]


def recover(repo: Path, ref: str, destination: Path) -> dict:
    tip = git(repo, "rev-parse", "--verify", "--end-of-options", f"{ref}^{{commit}}").decode().strip()
    commits = git(repo, "log", "--format=%H", "--reverse", tip, "--", ARCHIVE_PATH).decode().splitlines()
    if not commits:
        raise ValueError(f"{ref} has no release archives")
    manifest: dict = {"public_tip": tip, "snapshots": []}
    counts: Counter = Counter()
    unique: dict[str, set[str]] = {filename: set() for filename, _ in SCRIPT_NAMES.values()}
    seen = set()

    with zipfile.ZipFile(destination, "x", compression=zipfile.ZIP_DEFLATED) as result:
        for commit in commits:
            blob = git(repo, "rev-parse", f"{commit}:{ARCHIVE_PATH}").decode().strip()
            if blob in seen:
                continue
            data = git(repo, "cat-file", "blob", blob)
            expected = git(repo, "show", f"{commit}:{ARCHIVE_PATH}.sha256").split()
            digest = hashlib.sha256(data).hexdigest()
            if len(expected) != 2 or expected[0].lower() != digest.encode() or expected[1].lstrip(b"*") != ARCHIVE.encode():
                raise ValueError(f"{commit}: archive does not match the committed SHA-256 sidecar")
            seen.add(blob)
            with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as archive:
                version = archive.extractfile("VERSION").read()
                if not re.fullmatch(rb"[0-9]+\.[0-9]+\.[0-9]+(?:[._-][A-Za-z0-9.-]+)?\n", version):
                    raise ValueError(f"{commit}: unsafe VERSION value")
                version_id = version.decode("ascii").strip()
                prefix = f"snapshots/{version_id}_{commit[:12]}"
                row = {"version": version_id, "commit": commit, "archive_blob": blob,
                       "archive_sha256": digest, "directory": prefix, "scripts": {}, "other_members": []}
                result.writestr(f"{prefix}/VERSION", version)
                if "LICENSE" in archive.getnames():
                    result.writestr(f"{prefix}/LICENSE", archive.extractfile("LICENSE").read())
                for member in archive.getmembers():
                    if member.name not in SCRIPT_NAMES:
                        if member.name not in {"bin", "LICENSE", "VERSION"}:
                            row["other_members"].append(member.name)
                        continue
                    if not member.isfile():
                        raise ValueError(f"{commit}: unexpected member type: {member.name}")
                    filename, shebangs = SCRIPT_NAMES[member.name]
                    try:
                        text = decode_wrapper(archive.extractfile(member).read(), shebangs)
                    except ValueError as exc:
                        raise ValueError(f"{commit}: {member.name}: {exc}") from exc
                    result.writestr(f"{prefix}/{filename}", text)
                    sha256 = hashlib.sha256(text).hexdigest()
                    row["scripts"][filename] = {"member": member.name, "sha256": sha256, "bytes": len(text)}
                    counts[filename] += 1
                    unique[filename].add(sha256)
                manifest["snapshots"].append(row)
        manifest["archive_count"] = len(seen)
        manifest["version_count"] = len({row["version"] for row in manifest["snapshots"]})
        manifest["script_counts"] = dict(counts)
        manifest["unique_script_counts"] = {key: len(hashes) for key, hashes in unique.items()}
        result.writestr("manifest.json", json.dumps(manifest, indent=2, sort_keys=True) + "\n")
    return {key: value for key, value in manifest.items() if key != "snapshots"}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("destination", type=Path, help="new ZIP file (must not exist)")
    parser.add_argument("--repo", type=Path, default=ROOT)
    parser.add_argument("--ref", default="main", help="ref carrying the original assets-only history")
    args = parser.parse_args()
    try:
        if args.destination.exists():
            raise FileExistsError(args.destination)
        with tempfile.TemporaryDirectory(prefix=".source-archive-", dir=args.destination.parent) as tmp:
            staged = Path(tmp) / "history.zip"
            summary = recover(args.repo, args.ref, staged)
            with zipfile.ZipFile(staged) as archive:
                corrupt = archive.testzip()
                if corrupt is not None:
                    raise ValueError(f"invalid generated ZIP member: {corrupt}")
            with staged.open("rb") as source, args.destination.open("xb") as destination:
                shutil.copyfileobj(source, destination)
        print(json.dumps(summary, indent=2))
    except (OSError, subprocess.CalledProcessError, struct.error, tarfile.TarError, ValueError) as exc:
        parser.exit(1, f"recover_history: {exc}\n")


if __name__ == "__main__":
    main()
