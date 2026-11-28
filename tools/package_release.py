#!/usr/bin/env python3
"""Build the Linux amd64 bootstrap archive from an explicit source allowlist."""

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
ARCHIVE = f"{APP}_linux_amd64.tar.gz"
STANDALONE = f"{POOL}-linux-amd64"
ASSET_NAMES = (ARCHIVE, STANDALONE)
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
    if shebang != b"#!/bin/bash" or not pool.startswith(b"#!/usr/bin/env python3\n"):
        raise ValueError("unexpected entrypoint interpreter")

    output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".release-", dir=output) as temporary:
        stage = Path(temporary)
        with (stage / ARCHIVE).open("wb") as compressed:
            with gzip.GzipFile(filename="", mode="wb", fileobj=compressed, mtime=0) as stream:
                with tarfile.open(fileobj=stream, mode="w", format=tarfile.USTAR_FORMAT) as archive:
                    add_member(archive, "bin/", None)
                    add_member(archive, f"bin/{APP}", shebang + b"\n" + PACKAGED_PREAMBLE + body)
                    add_member(archive, f"bin/{POOL}", pool)
                    add_member(archive, "VERSION", version)
                    add_member(archive, "LICENSE", license_text)
        (stage / STANDALONE).write_bytes(pool)
        (stage / STANDALONE).chmod(0o755)
        for name in ASSET_NAMES:
            digest = hashlib.sha256((stage / name).read_bytes()).hexdigest()
            (stage / f"{name}.sha256").write_bytes(f"{digest}  {name}\n".encode("ascii"))
        for name in ASSET_NAMES:
            for asset in (name, f"{name}.sha256"):
                (stage / asset).replace(output / asset)

    return version_id.decode("ascii")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out-dir", type=Path, default=ROOT / "dist")
    args = parser.parse_args()
    try:
        version = package(ROOT, args.out_dir)
    except (OSError, ValueError) as exc:
        parser.exit(1, f"package_release: {exc}\n")
    print(f"Built {version}: {args.out_dir.resolve()}")


if __name__ == "__main__":
    main()
