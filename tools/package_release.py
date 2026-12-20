#!/usr/bin/env python3
"""Build reproducible Linux (amd64, arm64, armv7) release archives from an explicit allowlist."""

import argparse
import gzip
import hashlib
import io
from pathlib import Path
import re
import tarfile
import tempfile

ROOT = Path(__file__).resolve().parents[1]
APP = "vless-xhttp-reality-self"
POOL = f"{APP}-egress-pool"
ARCHES = ("amd64", "arm64", "armv7")
ARCHIVE = f"{APP}_linux_amd64.tar.gz"
STANDALONE = f"{POOL}-linux-amd64"
ARCHIVES = tuple(f"{APP}_linux_{arch}.tar.gz" for arch in ARCHES)
STANDALONES = tuple(f"{POOL}-linux-{arch}" for arch in ARCHES)
ASSET_NAMES = ARCHIVES + STANDALONES
PACKAGED_PREAMBLE = b"""\
# Installed command: keep the legacy maintenance entry linked to this version.
VXR_BINARY_PATH="$(readlink -f -- "${BASH_SOURCE[0]}")" || exit 1
export VXR_BINARY_PATH VXR_BINARY_MODE=1
"""


def load_text(root: Path, path: str) -> bytes:
    data = (root / path).read_bytes()
    if b"\r" in data or b"\0" in data or not data.endswith(b"\n"):
        raise ValueError(f"{path}: expected LF-terminated text")
    data.decode("utf-8")
    return data


def add_member(archive: tarfile.TarFile, name: str, data: bytes | None) -> None:
    info = tarfile.TarInfo(name)
    if data is None:
        info.type = tarfile.DIRTYPE
        info.mode = 0o755
        archive.addfile(info)
    else:
        info.mode = 0o755 if name.startswith("bin/") else 0o644
        info.size = len(data)
        archive.addfile(info, io.BytesIO(data))


def build_tar_gz_bytes(main_payload: bytes, pool: bytes, version: bytes, license_text: bytes) -> bytes:
    buf = io.BytesIO()
    with gzip.GzipFile(filename="", mode="wb", fileobj=buf, mtime=0) as stream:
        with tarfile.open(fileobj=stream, mode="w", format=tarfile.USTAR_FORMAT) as archive:
            add_member(archive, "bin/", None)
            add_member(archive, f"bin/{APP}", main_payload)
            add_member(archive, f"bin/{POOL}", pool)
            add_member(archive, "VERSION", version)
            add_member(archive, "LICENSE", license_text)
    return buf.getvalue()


def package(root: Path, output: Path) -> str:
    version = load_text(root, "VERSION")
    main = load_text(root, "scripts/install.sh")
    pool = load_text(root, "scripts/vpngate_top20.py")
    license_text = load_text(root, "LICENSE")
    version_id = version[:-1]
    if re.fullmatch(rb"[0-9]+\.[0-9]+\.[0-9]+([._-][A-Za-z0-9.-]+)?", version_id) is None:
        raise ValueError("VERSION is not accepted by the bootstrap")
    if version_id == b"0.23.36":
        raise ValueError("new archives must not reuse the original 0.23.36 version")
    if re.findall(rb'^APP_VERSION="([^"]+)"$', main, flags=re.MULTILINE) != [version_id]:
        raise ValueError("VERSION and scripts/install.sh APP_VERSION do not match")
    shebang, _, body = main.partition(b"\n")
    if shebang not in (b"#!/bin/bash", b"#!/usr/bin/env bash") or not pool.startswith(b"#!/usr/bin/env python3\n"):
        raise ValueError("unexpected entrypoint interpreter")

    pool_sha256 = hashlib.sha256(pool).hexdigest().encode("ascii")
    pinned_pool_hashes = re.findall(rb'^VPNGATE_SCRIPT_PINNED_SHA256="([0-9a-f]{64})"$', main, flags=re.MULTILINE)
    if pinned_pool_hashes and pinned_pool_hashes != [pool_sha256]:
        raise ValueError("scripts/install.sh VPNGATE_SCRIPT_PINNED_SHA256 does not match scripts/vpngate_top20.py")

    archive_bytes = build_tar_gz_bytes(shebang + b"\n" + PACKAGED_PREAMBLE + body, pool, version, license_text)

    output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".release-", dir=output) as temporary:
        stage = Path(temporary)
        summary_lines = []
        for name in ARCHIVES:
            (stage / name).write_bytes(archive_bytes)
        for name in STANDALONES:
            (stage / name).write_bytes(pool)
            (stage / name).chmod(0o755)
        for name in ASSET_NAMES:
            digest = hashlib.sha256((stage / name).read_bytes()).hexdigest()
            line = f"{digest}  {name}\n"
            (stage / f"{name}.sha256").write_bytes(line.encode("ascii"))
            summary_lines.append(line)
        (stage / "SHA256SUMS").write_bytes("".join(summary_lines).encode("ascii"))
        for name in ASSET_NAMES:
            for asset in (name, f"{name}.sha256"):
                (stage / asset).replace(output / asset)
        (stage / "SHA256SUMS").replace(output / "SHA256SUMS")

    return version_id.decode("ascii")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out-dir", type=Path, default=ROOT / "dist")
    args = parser.parse_args()
    try:
        version = package(ROOT, args.out_dir)
    except (OSError, ValueError) as exc:
        parser.exit(1, f"package_release: {exc}\n")
    print(f"Built {version} ({', '.join(ARCHES)}): {args.out_dir.resolve()}")


if __name__ == "__main__":
    main()
