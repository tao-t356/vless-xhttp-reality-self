#!/usr/bin/env python3
"""Render and check a standalone sing-box VLESS Reality Vision config for NAT."""

import argparse
import ipaddress
import json
import os
from pathlib import Path
import re
import secrets
import shutil
import subprocess
import urllib.parse
import uuid

FLOW = "xtls-rprx-vision"


def dns_name(value: str) -> str:
    labels = value.split(".")
    if len(value) > 253 or len(labels) < 2 or not all(
        re.fullmatch(r"[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?", label)
        for label in labels
    ) or not re.search(r"[a-zA-Z]", labels[-1]):
        raise argparse.ArgumentTypeError("expected a DNS name")
    return value.lower()


def public_host(value: str) -> str:
    if "%" in value:
        raise argparse.ArgumentTypeError("scoped IP addresses are not public endpoints")
    try:
        return str(ipaddress.ip_address(value))
    except ValueError:
        return dns_name(value)


def port(value: str) -> int:
    if re.fullmatch(r"[0-9]{1,5}", value) is None or not 1 <= int(value) <= 65535:
        raise argparse.ArgumentTypeError("expected a port from 1 to 65535")
    return int(value)


def reality_keys(sing_box: str) -> tuple[str, str]:
    result = subprocess.run(
        [sing_box, "generate", "reality-keypair"], capture_output=True, text=True, check=True, timeout=15,
    )
    keys = []
    for label in ("private", "public"):
        matches = re.findall(rf"^{label}key:\s*([A-Za-z0-9_-]{{43}})$", result.stdout, re.I | re.M)
        if len(matches) != 1:
            raise ValueError("sing-box returned an unexpected Reality key format")
        keys.append(matches[0])
    return keys[0], keys[1]


def profile(args: argparse.Namespace, private_key: str, public_key: str, ident: str, short_id: str) -> tuple[dict, str]:
    config = {
        "log": {"level": "info", "timestamp": True},
        "inbounds": [{
            "type": "vless", "tag": "alpine-nat-in", "listen": str(args.listen), "listen_port": args.listen_port,
            "users": [{"name": "alpine-nat", "uuid": ident, "flow": FLOW}],
            "tls": {"enabled": True, "server_name": args.sni, "reality": {
                "enabled": True, "handshake": {"server": args.sni, "server_port": 443},
                "private_key": private_key, "short_id": [short_id],
            }},
        }],
        "outbounds": [{"type": "direct", "tag": "direct"}],
        "route": {"final": "direct"},
    }
    host = f"[{args.public_host}]" if ":" in args.public_host else args.public_host
    query = urllib.parse.urlencode({
        "encryption": "none", "flow": FLOW, "security": "reality", "sni": args.sni,
        "fp": "chrome", "pbk": public_key, "sid": short_id, "type": "tcp",
    })
    return config, f"vless://{ident}@{host}:{args.public_port}?{query}#Alpine-NAT\n"


def write_private(path: Path, data: str) -> None:
    with open(path, "x", encoding="utf-8", newline="\n", opener=lambda name, flags: os.open(name, flags, 0o600)) as stream:
        stream.write(data)


def generate(args: argparse.Namespace) -> None:
    binary = shutil.which(args.sing_box)
    if binary is None:
        raise ValueError("sing-box is not installed; provide --sing-box with an existing executable")
    binary = str(Path(binary).resolve())
    output = args.out_dir.absolute()
    output.mkdir(mode=0o700)
    server, client = output / "sing-box.json", output / "client-uri.txt"
    try:
        private_key, public_key = reality_keys(binary)
        config, uri = profile(args, private_key, public_key, str(uuid.uuid4()), secrets.token_hex(8))
        write_private(server, json.dumps(config, indent=2) + "\n")
        subprocess.run([binary, "check", "-c", str(server)], capture_output=True, check=True, timeout=15)
        write_private(client, uri)
    except (OSError, ValueError, subprocess.SubprocessError):
        server.unlink(missing_ok=True)
        client.unlink(missing_ok=True)
        output.rmdir()
        raise


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sing-box", default="sing-box", help="path to an installed sing-box")
    parser.add_argument("--listen", default="0.0.0.0", type=ipaddress.ip_address)
    parser.add_argument("--listen-port", required=True, type=port, help="Alpine-side TCP port")
    parser.add_argument("--public-host", required=True, type=public_host, help="public NAT IP or DNS name")
    parser.add_argument("--public-port", required=True, type=port, help="public-facing TCP port")
    parser.add_argument("--sni", required=True, type=dns_name, help="Reality TLS handshake hostname")
    parser.add_argument("--out-dir", required=True, type=Path, help="new directory for the config and private client link")
    args = parser.parse_args()
    try:
        generate(args)
    except subprocess.SubprocessError as exc:
        # Avoid printing command output that may include newly generated secrets.
        parser.exit(1, f"sing-box could not generate keys or validate the config ({type(exc).__name__})\n")
    except (OSError, ValueError) as exc:
        parser.exit(1, f"alpine_nat_config: {exc}\n")
    print(f"Validated sing-box.json and wrote client-uri.txt in {args.out_dir.resolve()}")


if __name__ == "__main__":
    main()
