#!/usr/bin/env python3
from __future__ import annotations

import argparse
import base64
import concurrent.futures
import contextlib
import csv
import hashlib
import html
import ipaddress
import json
import os
import queue
import re
import secrets
import select
import shlex
import signal
import socket
import stat
import subprocess
import sys
import tempfile
import threading
import time
import urllib.parse
import urllib.request
import uuid
from pathlib import Path
from typing import Any, Callable, Iterator

try:
    import fcntl
except ImportError:  # pragma: no cover - Windows development/test host
    fcntl = None  # type: ignore[assignment]

APP_NAME = "vless-xhttp-reality-self"


def default_data_dir() -> Path:
    configured = os.environ.get("EGRESS_POOL_DATA_DIR") or os.environ.get("VPNGATE_TOP_DATA_DIR")
    if configured:
        return Path(configured)
    current = Path(f"/etc/{APP_NAME}/egress")
    legacy = Path(f"/etc/{APP_NAME}/vpngate")
    if not current.exists() and legacy.exists():
        return legacy
    return current


DATA_DIR = default_data_dir()
CONFIG_DIR = DATA_DIR / "configs"
STATE_FILE = DATA_DIR / "state.json"
STATE_LOCK_FILE = DATA_DIR / ".state.lock"
REFRESH_LOCK_FILE = DATA_DIR / ".operation.lock"
DAEMON_LOCK_FILE = REFRESH_LOCK_FILE
API_URL = "https://www.vpngate.net/api/iphone/"
HOME_URL = "https://www.vpngate.net/en/"
IP_CLASSIFY_URL = "https://api.ipapi.is/"

DEFAULT_TOP_N = 20
DEFAULT_MAX_SCAN = 90
DEFAULT_TEST_WORKERS = 1
MAX_TEST_WORKERS = 8
MAX_TOP_N = 50
MAX_SCAN = 500
DEFAULT_PORT_START = 33300
DEFAULT_PORT_END = 33499
DEFAULT_FRONT_PROTOCOL = "vless"
FRONT_PROTOCOLS = {"vless", "hy2", "anytls", "ss2022", "argo"}
DEFAULT_MIN_UPTIME_DAYS = int(os.environ.get("VPNGATE_TOP_MIN_UPTIME_DAYS", "7"))
HEALTH_CHECK_INTERVAL = int(os.environ.get("VPNGATE_TOP_HEALTH_INTERVAL", "60"))
HEALTH_CHECK_WORKERS = int(os.environ.get("VPNGATE_TOP_HEALTH_WORKERS", "5"))
HEALTH_FAILURE_THRESHOLD = max(2, min(10, int(os.environ.get("VPNGATE_TOP_HEALTH_FAILURE_THRESHOLD", "3"))))
HEALTH_PROBE_TABLE_OFFSET = 1000
REPLACE_SCAN_MAX = max(1, min(MAX_SCAN, int(os.environ.get("VPNGATE_TOP_REPLACE_SCAN", str(DEFAULT_MAX_SCAN)))))
MAX_FETCH_BYTES = 16 * 1024 * 1024
MAX_HOMEPAGE_BYTES = 4 * 1024 * 1024
MAX_OVPN_CONFIG_BYTES = 256 * 1024
MAX_CLASSIFY_BYTES = 128 * 1024
MAX_STATE_BYTES = 4 * 1024 * 1024
HEALTH_PROBE_URLS = tuple(
    url.strip()
    for url in os.environ.get(
        "VPNGATE_TOP_HEALTH_URLS",
        "https://api.ipify.org,https://icanhazip.com",
    ).split(",")
    if url.strip().startswith("https://")
)
HTTP_USER_AGENT = os.environ.get("EGRESS_POOL_USER_AGENT", "Mozilla/5.0 EdgePool/1.0")
PUBLIC_FEATURE_LABEL = os.environ.get("EGRESS_POOL_LABEL", "Smart egress pool")
PUBLIC_NODE_PREFIX = os.environ.get("EGRESS_POOL_NODE_PREFIX", "Edge")
PUBLIC_TAG_PREFIX = os.environ.get("EGRESS_POOL_TAG_PREFIX", "egress")
PUBLIC_USER_PREFIX = os.environ.get("EGRESS_POOL_USER_PREFIX", "eg")
PUBLIC_DEV_PREFIX = os.environ.get("EGRESS_POOL_DEV_PREFIX", "eg")
PUBLIC_SHOW_IP_TYPE = os.environ.get("EGRESS_POOL_SHOW_IP_TYPE", "0") == "1"
# VPNGate's public SoftEther relay subnet is a shared hosting/VPN endpoint, not
# a residential egress.  Skipping it avoids exhausting the keyless classifier
# rate limit before volunteer ISP nodes can be tested.
KNOWN_VPNGATE_HOSTING_NETWORKS = (ipaddress.ip_network("219.100.37.0/24"),)

stop_event = threading.Event()
silent_log = False
progress_enabled = False
_fallback_lock = threading.RLock()
_ip_classification_lock = threading.Lock()
_ip_classification_cache: dict[tuple[str, str], dict[str, Any]] = {}


def progress_bar(label: str, current: int, total: int) -> None:
    if not progress_enabled:
        return
    total = max(total, 1)
    current = max(0, min(current, total))
    width = 28
    filled = int(width * current / total)
    bar = "#" * filled + "-" * (width - filled)
    percent = int(100 * current / total)
    sys.stdout.write(f"\r{label} [{bar}] {percent:3d}%")
    sys.stdout.flush()


def progress_done(message: str = "") -> None:
    if not progress_enabled:
        return
    sys.stdout.write("\r" + " " * 80 + "\r")
    if message:
        print(message, flush=True)
    else:
        sys.stdout.flush()


def log(message: str) -> None:
    if silent_log:
        return
    line = f"{time.strftime('%Y-%m-%d %H:%M:%S')} {message}"
    print(line, flush=True)


def cleanup_legacy_logs() -> None:
    paths = [
        DATA_DIR / "vpngate-top20.log",
        DATA_DIR / "egress-pool.log",
        DATA_DIR.parent / "vpngate-top20.log",
        DATA_DIR.parent / "egress-pool.log",
        Path(f"/etc/{APP_NAME}/vpngate/vpngate-top20.log"),
    ]
    for path in paths:
        try:
            path.unlink()
        except FileNotFoundError:
            pass
        except OSError:
            pass


def ensure_private_dir(path: Path) -> None:
    path.mkdir(parents=True, exist_ok=True, mode=0o700)
    if path.is_symlink() or not path.is_dir():
        raise RuntimeError(f"unsafe data directory: {path}")
    try:
        path.chmod(0o700)
    except OSError:
        pass


def secure_fchmod(fd: int, mode: int) -> None:
    try:
        os.fchmod(fd, mode)
    except (AttributeError, OSError):
        pass


def secure_atomic_write(path: Path, data: bytes, mode: int = 0o600) -> None:
    ensure_private_dir(path.parent)
    fd, temp_name = tempfile.mkstemp(prefix=f".{path.name}.", suffix=".tmp", dir=str(path.parent))
    temp_path = Path(temp_name)
    try:
        secure_fchmod(fd, mode)
        with os.fdopen(fd, "wb") as handle:
            fd = -1
            handle.write(data)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(temp_path, path)
        try:
            path.chmod(mode)
        except OSError:
            pass
        if os.name == "posix":
            dir_fd = os.open(path.parent, os.O_RDONLY | getattr(os, "O_DIRECTORY", 0))
            try:
                os.fsync(dir_fd)
            finally:
                os.close(dir_fd)
    finally:
        if fd >= 0:
            os.close(fd)
        try:
            temp_path.unlink()
        except FileNotFoundError:
            pass


def secure_write_text(path: Path, text: str, mode: int = 0o600) -> None:
    secure_atomic_write(path, text.encode("utf-8"), mode=mode)


def secure_temp_text(directory: Path, prefix: str, suffix: str, text: str, mode: int = 0o600) -> Path:
    ensure_private_dir(directory)
    fd, temp_name = tempfile.mkstemp(prefix=prefix, suffix=suffix, dir=str(directory))
    temp_path = Path(temp_name)
    try:
        secure_fchmod(fd, mode)
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            fd = -1
            handle.write(text)
            handle.flush()
            os.fsync(handle.fileno())
        return temp_path
    except Exception:
        if fd >= 0:
            os.close(fd)
        try:
            temp_path.unlink()
        except OSError:
            pass
        raise


@contextlib.contextmanager
def file_lock(path: Path, blocking: bool = True) -> Iterator[None]:
    ensure_private_dir(path.parent)
    flags = os.O_RDWR | os.O_CREAT | getattr(os, "O_CLOEXEC", 0) | getattr(os, "O_NOFOLLOW", 0)
    fd = os.open(path, flags, 0o600)
    fallback_acquired = False
    try:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode):
            raise RuntimeError(f"unsafe lock file: {path}")
        secure_fchmod(fd, 0o600)
        if fcntl is not None:
            operation = fcntl.LOCK_EX | (0 if blocking else fcntl.LOCK_NB)
            try:
                fcntl.flock(fd, operation)
            except BlockingIOError as exc:
                raise RuntimeError(f"another operation is already active: {path.name}") from exc
        else:
            fallback_acquired = _fallback_lock.acquire(blocking=blocking)
            if not fallback_acquired:
                raise RuntimeError(f"another operation is already active: {path.name}")
        yield
    finally:
        if fcntl is not None:
            try:
                fcntl.flock(fd, fcntl.LOCK_UN)
            except OSError:
                pass
        elif fallback_acquired:
            _fallback_lock.release()
        os.close(fd)


def read_json(path: Path, default: Any) -> Any:
    try:
        info = path.lstat()
        if not stat.S_ISREG(info.st_mode) or info.st_size > MAX_STATE_BYTES:
            return default
        flags = os.O_RDONLY | getattr(os, "O_CLOEXEC", 0) | getattr(os, "O_NOFOLLOW", 0)
        fd = os.open(path, flags)
        with os.fdopen(fd, "r", encoding="utf-8") as handle:
            return json.load(handle)
    except (OSError, ValueError, json.JSONDecodeError):
        return default


def _write_json_unlocked(path: Path, data: Any) -> None:
    payload = json.dumps(data, ensure_ascii=False, indent=2).encode("utf-8")
    if len(payload) > MAX_STATE_BYTES:
        raise ValueError("state exceeds maximum size")
    secure_atomic_write(path, payload, mode=0o600)


def write_json(path: Path, data: Any) -> None:
    if path == STATE_FILE:
        with file_lock(STATE_LOCK_FILE):
            _write_json_unlocked(path, data)
    else:
        _write_json_unlocked(path, data)


def update_state(mutator: Callable[[dict[str, Any]], dict[str, Any]]) -> dict[str, Any]:
    with file_lock(STATE_LOCK_FILE):
        current = read_json(STATE_FILE, {})
        if not isinstance(current, dict):
            current = {}
        updated = mutator(current)
        if not isinstance(updated, dict):
            raise TypeError("state mutator must return a dictionary")
        _write_json_unlocked(STATE_FILE, updated)
        return updated


def ensure_auth() -> tuple[str, str]:
    credentials: dict[str, str] = {}

    def mutate(state: dict[str, Any]) -> dict[str, Any]:
        cfg = state.get("config")
        if not isinstance(cfg, dict):
            cfg = {}
        user = str(cfg.get("proxy_user") or "")
        password = str(cfg.get("proxy_pass") or "")
        if not user:
            user = compact_token(PUBLIC_USER_PREFIX, "eg", 8) + secrets.token_hex(4)
        if not password:
            password = secrets.token_urlsafe(18)
        cfg["proxy_user"] = user
        cfg["proxy_pass"] = password
        state["config"] = cfg
        credentials.update(user=user, password=password)
        return state

    update_state(mutate)
    return credentials["user"], credentials["password"]


def fetch_text(url: str, timeout: int = 18, max_bytes: int = MAX_FETCH_BYTES) -> str:
    parsed = urllib.parse.urlsplit(url)
    if parsed.scheme.lower() != "https" or not parsed.hostname or parsed.username or parsed.password:
        raise ValueError("only authenticated HTTPS URLs without embedded credentials are allowed")
    if max_bytes <= 0 or max_bytes > MAX_FETCH_BYTES:
        raise ValueError("invalid download size limit")
    req = urllib.request.Request(
        url,
        headers={
            "User-Agent": HTTP_USER_AGENT,
            "Accept": "text/plain,text/html,*/*",
        },
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        final_url = urllib.parse.urlsplit(resp.geturl())
        if final_url.scheme.lower() != "https":
            raise ValueError("HTTPS download redirected to an insecure URL")
        content_length = parse_int(resp.headers.get("Content-Length"), 0)
        if content_length > max_bytes:
            raise ValueError("download exceeds maximum size")
        payload = resp.read(max_bytes + 1)
    if len(payload) > max_bytes:
        raise ValueError("download exceeds maximum size")
    return payload.decode("utf-8", errors="replace")


def parse_int(value: Any, default: int = 0) -> int:
    try:
        return int(str(value).replace(",", "").strip())
    except (TypeError, ValueError):
        return default


def parse_float(value: Any, default: float = 0.0) -> float:
    try:
        return float(str(value).replace(",", "").strip())
    except (TypeError, ValueError):
        return default


def parse_uptime_seconds(value: Any) -> int:
    raw = str(value or "").replace(",", "").strip()
    if not raw:
        return 0
    if re.fullmatch(r"\d+(?:\.\d+)?", raw):
        return max(0, int(float(raw)))
    units = {
        "year": 31536000,
        "years": 31536000,
        "month": 2592000,
        "months": 2592000,
        "week": 604800,
        "weeks": 604800,
        "day": 86400,
        "days": 86400,
        "hour": 3600,
        "hours": 3600,
        "hr": 3600,
        "hrs": 3600,
        "minute": 60,
        "minutes": 60,
        "min": 60,
        "mins": 60,
        "second": 1,
        "seconds": 1,
        "sec": 1,
        "secs": 1,
    }
    total = 0
    for amount, unit in re.findall(r"(\d+(?:\.\d+)?)\s*([A-Za-z]+)", raw):
        multiplier = units.get(unit.lower())
        if multiplier:
            total += int(float(amount) * multiplier)
    return total


def parse_api_uptime_seconds(value: Any) -> int:
    raw = str(value or "").replace(",", "").strip()
    if re.fullmatch(r"\d+(?:\.\d+)?", raw):
        return max(0, int(float(raw) / 1000))
    return parse_uptime_seconds(raw)


def parse_homepage_uptime_seconds(text_row: str) -> int:
    segment = text_row
    sessions_match = re.search(r"\bsessions?\b", segment, re.I)
    if sessions_match:
        segment = segment[sessions_match.end() :]
    total_match = re.search(r"\bTotal\b", segment, re.I)
    if total_match:
        segment = segment[: total_match.start()]
    return parse_uptime_seconds(segment)


def format_uptime(seconds: Any) -> str:
    seconds = parse_int(seconds)
    if seconds <= 0:
        return "unknown"
    days = seconds // 86400
    hours = (seconds % 86400) // 3600
    if days > 0:
        return f"{days}d{hours}h"
    return f"{hours}h"


def safe_name(value: str) -> str:
    value = re.sub(r"[^A-Za-z0-9_.-]+", "_", value.strip())
    return value.strip("._") or "node"


def compact_token(value: str, fallback: str, max_len: int = 12) -> str:
    token = re.sub(r"[^A-Za-z0-9]+", "", value.strip())
    if not token:
        token = fallback
    return token[:max_len]


def public_type_prefix(ip_type: str, label: str) -> str:
    value = str(ip_type or "").strip().lower()
    if value == "hosting":
        return "hosting"
    if value == "mobile":
        return "mobile"
    if value == "residential":
        return "isp"
    label = str(label or "").strip()
    if label == "机房":
        return "hosting"
    if label == "移动":
        return "mobile"
    return "isp"


def public_node_name(country: str, label: str, ip_type: str, index: int) -> str:
    prefix = safe_name(PUBLIC_NODE_PREFIX).replace("_", "-")
    if PUBLIC_SHOW_IP_TYPE:
        return f"{prefix}-{country}-{label}{index}"
    type_prefix = public_type_prefix(ip_type, label)
    return f"{type_prefix}-{country.lower()}-{index:02d}"


def public_tag(idx: int, front_uuid: str) -> str:
    prefix = safe_name(PUBLIC_TAG_PREFIX).replace("_", "-")
    return f"{prefix}-{idx}-{safe_name(front_uuid[:10])}"


def normalize_front_protocol(value: Any) -> str:
    protocol = str(value or DEFAULT_FRONT_PROTOCOL).strip().lower()
    return protocol if protocol in FRONT_PROTOCOLS else DEFAULT_FRONT_PROTOCOL


def state_front_protocol(state: dict[str, Any] | None = None) -> str:
    if state is None:
        state = read_json(STATE_FILE, {})
    cfg = state.get("config", {}) if isinstance(state, dict) else {}
    if not isinstance(cfg, dict):
        cfg = {}
    return normalize_front_protocol(cfg.get("front_protocol"))


SAFE_OVPN_INLINE_BLOCKS = {"ca", "cert", "key", "tls-auth", "tls-crypt", "tls-crypt-v2"}
SAFE_OVPN_CIPHERS = {
    "AES-128-CBC",
    "AES-192-CBC",
    "AES-256-CBC",
    "AES-128-GCM",
    "AES-192-GCM",
    "AES-256-GCM",
    "CHACHA20-POLY1305",
}
SAFE_OVPN_AUTH_DIGESTS = {"SHA1", "SHA224", "SHA256", "SHA384", "SHA512"}
DANGEROUS_OVPN_DIRECTIVES = {
    "askpass",
    "auth-user-pass-verify",
    "cd",
    "chroot",
    "client-connect",
    "client-disconnect",
    "config",
    "daemon",
    "dev-node",
    "dhcp-option",
    "down",
    "down-pre",
    "group",
    "ifconfig",
    "ifconfig-ipv6",
    "ipchange",
    "iproute",
    "learn-address",
    "lladdr",
    "log",
    "log-append",
    "management",
    "plugin",
    "pull-filter",
    "redirect-gateway",
    "redirect-private",
    "route",
    "route-gateway",
    "route-ipv6",
    "route-ipv6-gateway",
    "route-metric",
    "route-nopull",
    "script-security",
    "setenv",
    "setenv-safe",
    "status",
    "syslog",
    "tls-verify",
    "tmp-dir",
    "up",
    "up-delay",
    "user",
    "writepid",
}


def normalize_ovpn_proto(value: Any) -> str:
    proto = str(value or "").strip().lower()
    if proto in {"udp", "udp4", "udp6"}:
        return "udp"
    if proto in {"tcp", "tcp4", "tcp6", "tcp-client", "tcp4-client", "tcp6-client"}:
        return "tcp-client"
    raise ValueError(f"unsupported OpenVPN protocol: {proto or '<empty>'}")


def validate_remote_host(value: Any) -> str:
    host = str(value or "").strip()
    if host.startswith("[") and host.endswith("]"):
        host = host[1:-1]
    if not host or len(host) > 253 or any(char.isspace() for char in host) or "%" in host:
        raise ValueError("invalid OpenVPN remote host")
    try:
        address = ipaddress.ip_address(host)
    except ValueError:
        try:
            ascii_host = host.rstrip(".").encode("idna").decode("ascii").lower()
        except UnicodeError as exc:
            raise ValueError("invalid OpenVPN remote hostname") from exc
        labels = ascii_host.split(".")
        if (
            not ascii_host
            or re.fullmatch(r"(?:0x[0-9a-f]+|[0-9.]+)", ascii_host)
            or any(not label or len(label) > 63 for label in labels)
            or any(not re.fullmatch(r"[a-z0-9](?:[a-z0-9-]*[a-z0-9])?", label) for label in labels)
            or ascii_host in {"localhost", "localhost.localdomain"}
            or ascii_host.endswith((".local", ".internal", ".home.arpa"))
        ):
            raise ValueError("invalid OpenVPN remote hostname")
        return ascii_host
    if not address.is_global:
        raise ValueError("OpenVPN remote must be a public IP address")
    return address.compressed


def validate_remote_port(value: Any) -> int:
    port = parse_int(value)
    if not 1 <= port <= 65535:
        raise ValueError("OpenVPN remote port must be in 1-65535")
    return port


def _safe_ovpn_tokens(line: str) -> list[str]:
    if len(line) > 4096 or "\x00" in line:
        raise ValueError("invalid OpenVPN configuration line")
    try:
        tokens = shlex.split(line, comments=True, posix=True)
    except ValueError as exc:
        raise ValueError("malformed OpenVPN configuration line") from exc
    if len(tokens) > 16:
        raise ValueError("OpenVPN configuration directive has too many arguments")
    return tokens


def sanitize_ovpn_config(
    config_text: str,
    expected_host: str = "",
    expected_port: int = 0,
    expected_proto: str = "",
) -> str:
    if not isinstance(config_text, str):
        raise ValueError("OpenVPN configuration must be text")
    encoded = config_text.encode("utf-8")
    if not encoded or len(encoded) > MAX_OVPN_CONFIG_BYTES or "\x00" in config_text:
        raise ValueError("OpenVPN configuration has an invalid size or encoding")

    remote: tuple[str, int, str] | None = None
    top_level_proto = ""
    passthrough: dict[str, str] = {}
    inline_blocks: dict[str, list[str]] = {}
    active_block = ""

    for raw_line in config_text.replace("\r\n", "\n").replace("\r", "\n").split("\n"):
        line = raw_line.strip()
        if active_block:
            closing = re.fullmatch(r"</([A-Za-z0-9-]+)>", line)
            if closing:
                if closing.group(1).lower() != active_block:
                    raise ValueError("mismatched OpenVPN inline block")
                active_block = ""
                continue
            if re.fullmatch(r"</?[A-Za-z0-9-]+>", line):
                raise ValueError("nested OpenVPN inline blocks are not allowed")
            inline_blocks[active_block].append(raw_line.rstrip())
            continue
        if not line or line.startswith(("#", ";")):
            continue
        opening = re.fullmatch(r"<([A-Za-z0-9-]+)>", line)
        if opening:
            tag = opening.group(1).lower()
            if tag not in SAFE_OVPN_INLINE_BLOCKS or tag in inline_blocks:
                raise ValueError(f"unsafe or duplicate OpenVPN inline block: {tag}")
            inline_blocks[tag] = []
            active_block = tag
            continue
        if line.startswith("<"):
            raise ValueError("malformed OpenVPN inline block")

        tokens = _safe_ovpn_tokens(line)
        if not tokens:
            continue
        directive = tokens[0].lower()
        if directive.startswith("--"):
            directive = directive[2:]
        if (
            directive in DANGEROUS_OVPN_DIRECTIVES
            or directive.startswith("management-")
            or directive.startswith("route-")
            or directive.endswith("-script")
        ):
            raise ValueError(f"unsafe OpenVPN directive: {directive}")

        if directive == "remote":
            if remote is not None or len(tokens) not in {3, 4}:
                raise ValueError("exactly one valid OpenVPN remote is required")
            host = validate_remote_host(tokens[1])
            port = validate_remote_port(tokens[2])
            remote_proto = normalize_ovpn_proto(tokens[3]) if len(tokens) == 4 else ""
            remote = (host, port, remote_proto)
        elif directive == "proto":
            if top_level_proto or len(tokens) != 2:
                raise ValueError("exactly one OpenVPN proto directive is required")
            top_level_proto = normalize_ovpn_proto(tokens[1])
        elif directive in {"cipher", "data-ciphers-fallback"}:
            cipher = tokens[1].upper() if len(tokens) == 2 else ""
            if directive in passthrough or cipher not in SAFE_OVPN_CIPHERS:
                raise ValueError(f"invalid OpenVPN {directive} directive")
            passthrough[directive] = f"{directive} {cipher}"
        elif directive == "data-ciphers":
            ciphers = [cipher.upper() for cipher in tokens[1].split(":")] if len(tokens) == 2 else []
            if directive in passthrough or not ciphers or any(cipher not in SAFE_OVPN_CIPHERS for cipher in ciphers):
                raise ValueError("invalid OpenVPN data-ciphers directive")
            passthrough[directive] = f"data-ciphers {':'.join(ciphers)}"
        elif directive == "auth":
            digest = tokens[1].upper() if len(tokens) == 2 else ""
            if directive in passthrough or digest not in SAFE_OVPN_AUTH_DIGESTS:
                raise ValueError("invalid OpenVPN auth directive")
            passthrough[directive] = f"auth {digest}"
        elif directive == "remote-cert-tls":
            if len(tokens) != 2 or tokens[1].lower() != "server":
                raise ValueError("remote-cert-tls must require a server certificate")
            passthrough[directive] = "remote-cert-tls server"
        elif directive == "key-direction":
            if len(tokens) != 2 or tokens[1] not in {"0", "1"}:
                raise ValueError("invalid OpenVPN key-direction")
            passthrough[directive] = f"key-direction {tokens[1]}"
        elif directive == "tls-version-min":
            if len(tokens) != 2 or not re.fullmatch(r"1\.[2-3]", tokens[1]):
                raise ValueError("invalid OpenVPN minimum TLS version")
            passthrough[directive] = f"tls-version-min {tokens[1]}"
        elif directive == "explicit-exit-notify":
            if len(tokens) not in {1, 2} or (len(tokens) == 2 and not 0 <= parse_int(tokens[1], -1) <= 5):
                raise ValueError("invalid OpenVPN explicit-exit-notify")
            passthrough[directive] = " ".join([directive, *tokens[1:]])
        elif directive in {"auth-nocache", "client", "nobind", "persist-key", "persist-tun", "tls-client", "remote-random"}:
            if len(tokens) != 1:
                raise ValueError(f"invalid OpenVPN {directive} directive")
        elif directive == "dev":
            if len(tokens) != 2 or not re.fullmatch(r"tun\d*", tokens[1].lower()):
                raise ValueError("only tun OpenVPN devices are allowed")
        elif directive == "resolv-retry":
            if len(tokens) != 2 or (tokens[1].lower() != "infinite" and not 0 <= parse_int(tokens[1], -1) <= 60):
                raise ValueError("invalid OpenVPN resolv-retry")
        elif directive in {"verb", "mute"}:
            upper = 4 if directive == "verb" else 1000
            if len(tokens) != 2 or not 0 <= parse_int(tokens[1], -1) <= upper:
                raise ValueError(f"invalid OpenVPN {directive} directive")
        elif directive == "auth-user-pass":
            if len(tokens) != 1:
                raise ValueError("OpenVPN auth-user-pass may not reference a remote-controlled file")
        else:
            raise ValueError(f"unsupported OpenVPN directive: {directive}")

    if active_block:
        raise ValueError(f"unterminated OpenVPN inline block: {active_block}")
    if remote is None:
        raise ValueError("OpenVPN configuration has no remote endpoint")
    host, port, remote_proto = remote
    proto = top_level_proto or remote_proto
    if not proto:
        raise ValueError("OpenVPN configuration has no supported protocol")
    if remote_proto and top_level_proto and remote_proto != top_level_proto:
        raise ValueError("OpenVPN proto and remote protocol disagree")
    if "ca" not in inline_blocks or not inline_blocks["ca"]:
        raise ValueError("OpenVPN configuration must embed its CA certificate")
    if ("cert" in inline_blocks) != ("key" in inline_blocks):
        raise ValueError("OpenVPN client certificate and key must be provided together")

    if expected_host and validate_remote_host(expected_host).casefold() != host.casefold():
        raise ValueError("OpenVPN remote host does not match source metadata")
    if expected_port and validate_remote_port(expected_port) != port:
        raise ValueError("OpenVPN remote port does not match source metadata")
    if expected_proto and normalize_ovpn_proto(expected_proto) != proto:
        raise ValueError("OpenVPN protocol does not match source metadata")

    output = [
        "client",
        "dev tun",
        f"proto {proto}",
        f"remote {host} {port}",
        "resolv-retry 2",
        "nobind",
        "persist-key",
        "persist-tun",
        "auth-nocache",
        "verb 3",
    ]
    for directive in (
        "cipher",
        "auth",
        "data-ciphers",
        "data-ciphers-fallback",
        "remote-cert-tls",
        "tls-version-min",
        "key-direction",
        "explicit-exit-notify",
    ):
        if directive in passthrough:
            output.append(passthrough[directive])
    for tag in ("ca", "cert", "key", "tls-auth", "tls-crypt", "tls-crypt-v2"):
        if tag not in inline_blocks:
            continue
        output.append(f"<{tag}>")
        output.extend(inline_blocks[tag])
        output.append(f"</{tag}>")
    sanitized = "\n".join(output) + "\n"
    if len(sanitized.encode("utf-8")) > MAX_OVPN_CONFIG_BYTES:
        raise ValueError("sanitized OpenVPN configuration exceeds maximum size")
    return sanitized


def parse_remote(config_text: str, fallback_ip: str = "", fallback_port: int = 0, fallback_proto: str = "") -> tuple[str, int, str]:
    remote_host = fallback_ip
    remote_port = fallback_port
    proto = fallback_proto
    for raw_line in config_text.splitlines():
        line = raw_line.strip()
        if not line or line.startswith(("#", ";")):
            continue
        try:
            parts = shlex.split(line, comments=True, posix=True)
        except ValueError:
            continue
        if not parts:
            continue
        if parts[0].lower() == "proto" and len(parts) >= 2:
            proto = parts[1].lower()
        elif parts[0].lower() == "remote" and len(parts) >= 3:
            remote_host = parts[1]
            remote_port = parse_int(parts[2], remote_port)
            if len(parts) >= 4:
                proto = parts[3].lower()
    return remote_host, remote_port, proto or "unknown"


def api_rows(text: str) -> list[dict[str, str]]:
    if "<html" in text.lower() or "OpenVPN_ConfigData_Base64" not in text:
        return []
    lines = [line for line in text.splitlines() if line and not line.startswith("*")]
    if lines and lines[0].startswith("#"):
        lines[0] = lines[0][1:]
    rows = list(csv.DictReader(lines))
    return [row for row in rows if row.get("OpenVPN_ConfigData_Base64")]


def node_from_api_row(row: dict[str, str]) -> dict[str, Any] | None:
    encoded = row.get("OpenVPN_ConfigData_Base64") or ""
    try:
        compact_encoded = "".join(encoded.split())
        if not compact_encoded or len(compact_encoded) > ((MAX_OVPN_CONFIG_BYTES + 2) // 3) * 4:
            return None
        config_text = base64.b64decode(compact_encoded.encode("ascii"), validate=True).decode("utf-8", errors="strict")
        ip = row.get("IP", "")
        config_text = sanitize_ovpn_config(config_text, expected_host=ip)
    except (UnicodeError, ValueError):
        return None
    remote_host, remote_port, proto = parse_remote(config_text, ip)
    if not remote_host or remote_port <= 0:
        return None
    return {
        "id": safe_name(f"{row.get('CountryShort') or 'XX'}_{ip or remote_host}_{remote_port}_{proto}"),
        "source": "api",
        "country": row.get("CountryLong", ""),
        "country_short": (row.get("CountryShort") or "XX").upper(),
        "host_name": row.get("HostName", ""),
        "ip": ip or remote_host,
        "remote_host": remote_host,
        "remote_port": remote_port,
        "proto": proto,
        "ping_ms": parse_int(row.get("Ping")),
        "speed_bps": parse_int(row.get("Speed")),
        "uptime_seconds": parse_api_uptime_seconds(row.get("Uptime")),
        "score": parse_int(row.get("Score")),
        "sessions": parse_int(row.get("NumVpnSessions")),
        "config_text": config_text,
    }


def strip_tags(value: str) -> str:
    value = re.sub(r"<br\s*/?>", "\n", value, flags=re.I)
    value = re.sub(r"<[^>]+>", " ", value)
    return re.sub(r"[ \t\r\f\v]+", " ", html.unescape(value))


def homepage_download_url(qs: dict[str, list[str]], host: str, port: int, proto: str) -> str:
    params = {
        "sid": qs.get("sid", [""])[0],
        "tcp": "1" if proto == "tcp" else "0",
        "host": host,
        "port": str(port),
        "hid": qs.get("hid", [""])[0],
    }
    suffix = f"/profile_{safe_name(host)}_{proto}_{port}.ovpn"
    return "https://www.vpngate.net/common/openvpn_download.aspx?" + urllib.parse.urlencode(params) + "&" + suffix


def homepage_meta(text: str, max_rows: int) -> list[dict[str, Any]]:
    rows = re.findall(r"<tr\b[^>]*>.*?</tr>", text, re.I | re.S)
    metas: list[dict[str, Any]] = []
    for row_html in rows:
        link_match = re.search(r"href=['\"](do_openvpn\.aspx\?[^'\"]+)['\"]", row_html, re.I)
        if not link_match:
            continue
        link = html.unescape(link_match.group(1))
        qs = urllib.parse.parse_qs(urllib.parse.urlsplit(link).query)
        sid = qs.get("sid", [""])[0]
        hid = qs.get("hid", [""])[0]
        fqdn = qs.get("fqdn", [""])[0]
        ip = qs.get("ip", [""])[0]
        tcp = parse_int(qs.get("tcp", ["0"])[0])
        udp = parse_int(qs.get("udp", ["0"])[0])
        if not sid or not hid or not (ip or fqdn):
            continue
        if tcp > 0:
            proto = "tcp"
            port = tcp
        elif udp > 0:
            proto = "udp"
            port = udp
        else:
            continue
        country_short = "XX"
        country = ""
        country_match = re.search(r"flags/([A-Za-z]{2})\.png[^>]*>\s*<br>\s*([^<]+)", row_html, re.I)
        if country_match:
            country_short = country_match.group(1).upper()
            country = html.unescape(country_match.group(2)).strip()
        text_row = strip_tags(row_html)
        speed_mbps = 0.0
        ping_ms = 0
        speed_match = re.search(r"([\d.]+)\s*Mbps", text_row, re.I)
        ping_match = re.search(r"Ping:\s*(\d+)\s*ms", text_row, re.I)
        if speed_match:
            speed_mbps = parse_float(speed_match.group(1))
        if ping_match:
            ping_ms = parse_int(ping_match.group(1))
        uptime_seconds = parse_homepage_uptime_seconds(text_row)
        metas.append(
            {
                "qs": qs,
                "country": country,
                "country_short": country_short,
                "host_name": fqdn,
                "ip": ip or fqdn,
                "host": ip or fqdn,
                "port": port,
                "proto": proto,
                "ping_ms": ping_ms,
                "speed_bps": int(speed_mbps * 1000 * 1000),
                "uptime_seconds": uptime_seconds,
            }
        )
    metas.sort(key=lambda n: (n["ping_ms"] or 999999, -n["speed_bps"]))
    return metas[:max_rows]


def node_from_home_meta(meta: dict[str, Any]) -> dict[str, Any] | None:
    try:
        config_text = fetch_text(
            homepage_download_url(meta["qs"], meta["host"], meta["port"], meta["proto"]),
            timeout=18,
            max_bytes=MAX_OVPN_CONFIG_BYTES,
        )
        config_text = sanitize_ovpn_config(
            config_text,
            expected_host=str(meta["host"]),
            expected_port=parse_int(meta["port"]),
            expected_proto=str(meta["proto"]),
        )
    except Exception as exc:
        log(f"homepage config download failed for {meta.get('host')}:{meta.get('port')}: {exc}")
        return None
    if "remote " not in config_text or "<html" in config_text.lower():
        return None
    remote_host, remote_port, proto = parse_remote(config_text, meta["host"], meta["port"], meta["proto"])
    if not remote_host or remote_port <= 0:
        return None
    return {
        "id": safe_name(f"{meta.get('country_short') or 'XX'}_{meta.get('ip') or remote_host}_{remote_port}_{proto}"),
        "source": "homepage",
        "country": meta.get("country", ""),
        "country_short": (meta.get("country_short") or "XX").upper(),
        "host_name": meta.get("host_name", ""),
        "ip": meta.get("ip") or remote_host,
        "remote_host": remote_host,
        "remote_port": remote_port,
        "proto": proto,
        "ping_ms": meta.get("ping_ms", 0),
        "speed_bps": meta.get("speed_bps", 0),
        "uptime_seconds": parse_int(meta.get("uptime_seconds")),
        "score": 0,
        "sessions": 0,
        "config_text": config_text,
    }


def fetch_candidates(max_scan: int) -> list[dict[str, Any]]:
    candidates: list[dict[str, Any]] = []
    seen: set[str] = set()
    try:
        log("fetching source API with verified TLS")
        rows = api_rows(fetch_text(API_URL, timeout=15, max_bytes=MAX_FETCH_BYTES))
        for row in rows[:max_scan]:
            node = node_from_api_row(row)
            if not node:
                continue
            key = node["ip"] or node["remote_host"]
            if key in seen:
                continue
            seen.add(key)
            candidates.append(node)
    except Exception as exc:
        log(f"API fetch failed: {exc}")
    if candidates:
        log(f"API candidates: {len(candidates)}")
        return candidates

    log("source API unavailable, falling back to source homepage")
    page = fetch_text(HOME_URL, timeout=20, max_bytes=MAX_HOMEPAGE_BYTES)
    metas = homepage_meta(page, max_scan)
    for meta in metas:
        key = meta["ip"] or meta["host"]
        if key in seen:
            continue
        node = node_from_home_meta(meta)
        if not node:
            continue
        seen.add(key)
        candidates.append(node)
    log(f"homepage candidates: {len(candidates)}")
    return candidates


_HOSTING_PROVIDER_MARKERS = (
    "amazon web services", "aws", "azure", "cloudflare", "digitalocean", "google cloud",
    "google llc", "hetzner", "linode", "leaseweb", "microsoft", "oracle cloud", "ovh",
    "softether", "tencent cloud", "vultr",
)
_MOBILE_PROVIDER_MARKERS = ("docomo", "mobile", "wireless")
_RESIDENTIAL_ISP_MARKERS = (
    "broadband", "cable", "comcast", "communications", "kddi", "korea telecom", "ntt",
    "orange", "softbank", "telecom", "telefonica", "telstra", "verizon", "vodafone",
)


def _classification_result(
    ip_type: str,
    label: str,
    country_short: str = "",
    country: str = "",
    isp: str = "",
    asn: str = "",
) -> dict[str, Any]:
    return {
        "ip_type": ip_type,
        "ip_type_label": label,
        "country_short": country_short,
        "country": country,
        "isp": isp,
        "asn": asn,
    }


def classify_reduced_ipapi_response(item: dict[str, Any]) -> dict[str, Any]:
    """Classify the documented keyless ipapi.is response without treating unknowns as residential."""
    unknown = _classification_result("unknown", "未知")
    company = item.get("company")
    asn = item.get("asn")
    if not isinstance(company, str) or not isinstance(asn, str) or not isinstance(item.get("is_bogon"), bool):
        return unknown
    if item["is_bogon"]:
        return unknown
    provider = " ".join((company, asn)).casefold()
    result_args = {
        "country": str(item.get("country") or ""),
        "isp": company,
        "asn": asn,
    }
    if any(marker in provider for marker in _HOSTING_PROVIDER_MARKERS):
        return _classification_result("hosting", "机房", **result_args)
    if any(marker in provider for marker in _MOBILE_PROVIDER_MARKERS):
        return _classification_result("mobile", "移动", **result_args)
    if any(marker in provider for marker in _RESIDENTIAL_ISP_MARKERS):
        return _classification_result("residential", "住宅", **result_args)
    return unknown


def _classify_ip_uncached(ip: str) -> dict[str, Any]:
    unknown = _classification_result("unknown", "未知")
    try:
        address = ipaddress.ip_address(ip)
        if address.version != 4 or not address.is_global:
            return unknown
        query = {"q": address.compressed}
        api_key = os.environ.get("EGRESS_POOL_IPAPI_KEY", "").strip()
        if api_key:
            query["key"] = api_key
        url = IP_CLASSIFY_URL + "?" + urllib.parse.urlencode(query)
        item = json.loads(fetch_text(url, timeout=12, max_bytes=MAX_CLASSIFY_BYTES))
    except (OSError, ValueError, json.JSONDecodeError) as exc:
        log(f"IP classification failed for {ip}: {exc}")
        return unknown
    if not isinstance(item, dict) or str(item.get("ip") or "") != address.compressed:
        return unknown

    required_flags = (
        "is_bogon",
        "is_mobile",
        "is_satellite",
        "is_crawler",
        "is_datacenter",
        "is_tor",
        "is_proxy",
        "is_vpn",
        "is_abuser",
    )
    if not all(isinstance(item.get(flag), bool) for flag in required_flags):
        return classify_reduced_ipapi_response(item)
    company = item.get("company") if isinstance(item.get("company"), dict) else {}
    asn = item.get("asn") if isinstance(item.get("asn"), dict) else {}
    location = item.get("location") if isinstance(item.get("location"), dict) else {}
    network_type = str(company.get("type") or asn.get("type") or "").strip().lower()
    if item["is_mobile"]:
        ip_type, label = "mobile", "移动"
    elif (
        item["is_bogon"]
        or item["is_crawler"]
        or item["is_datacenter"]
        or item["is_tor"]
        or item["is_proxy"]
        or item["is_vpn"]
        or item["is_abuser"]
    ):
        ip_type, label = "hosting", "机房"
    elif item["is_satellite"]:
        ip_type, label = "unknown", "未知"
    elif network_type == "isp":
        ip_type, label = "residential", "住宅"
    else:
        ip_type, label = "unknown", "未知"
    return _classification_result(
        ip_type,
        label,
        country_short=str(location.get("country_code") or "").upper(),
        country=str(location.get("country") or ""),
        isp=str(company.get("name") or asn.get("org") or ""),
        asn=str(asn.get("asn") or ""),
    )


def classify_ip(ip: str) -> dict[str, Any]:
    """Classify one public IP once per process and API key.

    A refresh can probe several VPN endpoints that share the same NAT egress.
    Reusing verified non-unknown results prevents those probes from needlessly
    spending the keyless classifier request budget.
    """
    try:
        address = ipaddress.ip_address(ip)
    except ValueError:
        return _classification_result("unknown", "未知")
    if address.version != 4 or not address.is_global:
        return _classification_result("unknown", "未知")
    api_key = os.environ.get("EGRESS_POOL_IPAPI_KEY", "").strip()
    cache_key = (address.compressed, api_key)
    with _ip_classification_lock:
        cached = _ip_classification_cache.get(cache_key)
        if cached is not None:
            return dict(cached)
        result = _classify_ip_uncached(address.compressed)
        if str(result.get("ip_type") or "").lower() != "unknown":
            _ip_classification_cache[cache_key] = dict(result)
        return result


def is_known_vpngate_hosting_endpoint(node: dict[str, Any]) -> bool:
    try:
        address = ipaddress.ip_address(str(node.get("remote_host") or node.get("ip") or ""))
    except ValueError:
        return False
    return address.version == 4 and any(address in network for network in KNOWN_VPNGATE_HOSTING_NETWORKS)


def filter_known_vpngate_hosting_candidates(candidates: list[dict[str, Any]]) -> list[dict[str, Any]]:
    filtered: list[dict[str, Any]] = []
    for node in candidates:
        if is_known_vpngate_hosting_endpoint(node):
            log(f"skipping known hosting VPNGate relay: {node.get('remote_host') or node.get('ip')}")
            continue
        filtered.append(node)
    return filtered


def enrich_ip_types(nodes: list[dict[str, Any]]) -> None:
    ips: list[str] = []
    for node in nodes:
        ip = str(node.get("ip") or node.get("remote_host") or "")
        try:
            address = ipaddress.ip_address(ip)
        except ValueError:
            continue
        if address.version == 4 and address.is_global and address.compressed not in ips:
            ips.append(address.compressed)

    result: dict[str, dict[str, Any]] = {}
    if ips:
        with concurrent.futures.ThreadPoolExecutor(max_workers=min(4, len(ips))) as executor:
            future_map = {executor.submit(classify_ip, ip): ip for ip in ips}
            for future in concurrent.futures.as_completed(future_map):
                ip = future_map[future]
                try:
                    result[ip] = future.result()
                except Exception as exc:
                    log(f"IP classification failed for {ip}: {exc}")
    for node in nodes:
        ip = str(node.get("ip") or node.get("remote_host") or "")
        item = result.get(ip, {"ip_type": "unknown", "ip_type_label": "未知"})
        node["ip_type"] = item.get("ip_type", "unknown")
        node["ip_type_label"] = item.get("ip_type_label", "未知")
        if item.get("country_short"):
            node["country_short"] = item["country_short"]
        if item.get("country"):
            node["country"] = item["country"]
        node["isp"] = item.get("isp") or ""
        node["asn"] = item.get("asn") or ""


def tcp_latency(host: str, port: int, timeout: float = 3.0) -> int:
    started = time.time()
    try:
        with socket.create_connection((host, port), timeout=timeout):
            return max(1, int((time.time() - started) * 1000))
    except OSError:
        return 0


def openvpn_base_command(config_file: str, dev: str) -> list[str]:
    command = [
        "openvpn",
        "--config",
        config_file,
        "--dev",
        dev,
        "--dev-type",
        "tun",
        "--pull-filter",
        "ignore",
        "route-ipv6",
        "--pull-filter",
        "ignore",
        "ifconfig-ipv6",
        "--route-delay",
        "2",
        "--connect-retry-max",
        "1",
        "--connect-timeout",
        "12",
        "--script-security",
        "0",
        "--data-ciphers",
        "AES-128-CBC:AES-256-GCM:AES-128-GCM:CHACHA20-POLY1305",
        "--verb",
        "3",
        "--route-nopull",
    ]
    if Path("/etc/ssl/certs").exists():
        command.extend(["--capath", "/etc/ssl/certs"])
    return command


def wait_openvpn_ready(proc: subprocess.Popen[str], timeout: int) -> tuple[bool, int, str]:
    lines: queue.Queue[str | None] = queue.Queue(maxsize=200)
    drain_only = threading.Event()

    def reader() -> None:
        assert proc.stdout is not None
        for line in proc.stdout:
            if drain_only.is_set():
                continue
            try:
                lines.put(line.rstrip(), timeout=0.2)
            except queue.Full:
                pass
        if not drain_only.is_set():
            try:
                lines.put(None, timeout=0.2)
            except queue.Full:
                pass

    threading.Thread(target=reader, daemon=True).start()
    started = time.time()
    tail = ""
    try:
        while time.time() - started < timeout:
            try:
                line = lines.get(timeout=0.5)
            except queue.Empty:
                if proc.poll() is not None:
                    break
                continue
            if line is None:
                break
            tail = line[-240:]
            lower = line.lower()
            if "initialization sequence completed" in lower:
                return True, max(1, int((time.time() - started) * 1000)), tail
            if "auth_failed" in lower or "fatal" in lower or "cannot ioctl" in lower:
                break
        return False, 0, tail
    finally:
        drain_only.set()


def stop_process(proc: subprocess.Popen[str] | None) -> None:
    if proc is None or proc.poll() is not None:
        return
    proc.terminate()
    try:
        proc.wait(timeout=5)
    except subprocess.TimeoutExpired:
        proc.kill()


def cleanup_test_route(table: int) -> None:
    for _ in range(3):
        result = subprocess.run(["ip", "rule", "del", "table", str(table)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        if result.returncode != 0:
            break
    subprocess.run(["ip", "route", "flush", "table", str(table)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def setup_test_route(dev: str, table: int) -> None:
    cleanup_test_route(table)
    subprocess.run(["ip", "route", "add", "default", "dev", dev, "table", str(table)], check=True)
    subprocess.run(["ip", "rule", "add", "oif", dev, "table", str(table)], check=True)
    for scope in ["all", "default", dev]:
        subprocess.run(["sysctl", "-w", f"net.ipv4.conf.{scope}.rp_filter=2"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def probe_tunnel_egress(dev: str, table: int, connect_timeout: int = 5, max_time: int = 10) -> tuple[bool, str]:
    try:
        setup_test_route(dev, table)
        failures: list[str] = []
        if not HEALTH_PROBE_URLS:
            return False, "no verified HTTPS health endpoints configured"
        for url in HEALTH_PROBE_URLS:
            result = subprocess.run(
                [
                    "curl",
                    "-4",
                    "-fsS",
                    "--proto",
                    "=https",
                    "--connect-timeout",
                    str(connect_timeout),
                    "--max-time",
                    str(max_time),
                    "--interface",
                    dev,
                    url,
                ],
                text=True,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )
            output = (result.stdout or result.stderr or "").strip()
            if result.returncode == 0:
                try:
                    address = ipaddress.ip_address(output)
                    if address.version == 4 and address.is_global:
                        return True, address.compressed
                except ValueError:
                    pass
            failures.append(f"{urllib.parse.urlsplit(url).hostname}: {output[-120:]}")
        return False, "; ".join(failures)[-240:]
    except Exception as exc:
        return False, str(exc)
    finally:
        cleanup_test_route(table)


def test_node(args: tuple[int, dict[str, Any]]) -> dict[str, Any]:
    idx, node = args
    host = str(node.get("remote_host") or node.get("ip"))
    port = parse_int(node.get("remote_port"))
    node = dict(node)
    node["tcp_latency_ms"] = tcp_latency(host, port) if "tcp" in str(node.get("proto", "")).lower() else 0
    config_text = sanitize_ovpn_config(
        str(node.get("config_text") or ""),
        expected_host=host,
        expected_port=port,
        expected_proto=str(node.get("proto") or ""),
    )
    node["config_text"] = config_text
    temp_path = secure_temp_text(CONFIG_DIR, prefix=f"test_{idx}_", suffix=".ovpn", text=config_text)
    proc: subprocess.Popen[str] | None = None
    try:
        dev = f"{compact_token(PUBLIC_DEV_PREFIX, 'eg', 8)}t{idx:x}"
        if len(dev.encode("utf-8")) > 15:
            raise ValueError("generated OpenVPN test device name is too long")
        proc = subprocess.Popen(
            openvpn_base_command(str(temp_path), dev),
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            encoding="utf-8",
            errors="replace",
        )
        ok, handshake_ms, tail = wait_openvpn_ready(proc, 16)
        egress_message = ""
        if ok:
            ok, egress_message = probe_tunnel_egress(dev, 620 + idx)
            if ok:
                node["egress_ip"] = egress_message
                egress_classification = classify_ip(egress_message)
                node["egress_ip_type"] = egress_classification.get("ip_type", "unknown")
                node["egress_ip_type_label"] = egress_classification.get("ip_type_label", "未知")
                if str(node["egress_ip_type"]).lower() != "residential":
                    ok = False
                    egress_message = f"actual egress {egress_message} is not verified residential ISP"
                else:
                    node["ip_type"] = "residential"
                    node["ip_type_label"] = "住宅"
                    node["isp"] = egress_classification.get("isp") or ""
                    node["asn"] = egress_classification.get("asn") or ""
        node["available"] = ok
        node["handshake_ms"] = handshake_ms
        node["probe_message"] = "ok" if ok else (egress_message or tail)
    except Exception as exc:
        node["available"] = False
        node["probe_message"] = str(exc)
    finally:
        stop_process(proc)
        try:
            temp_path.unlink()
        except OSError:
            pass
    latencies = [parse_int(node.get("tcp_latency_ms")), parse_int(node.get("ping_ms")), parse_int(node.get("handshake_ms"))]
    node["latency_ms"] = min([v for v in latencies if v > 0], default=0)
    return node


def choose_free_ports(
    count: int,
    start: int,
    end: int,
    preferred: list[int] | None = None,
) -> list[int]:
    ports: list[int] = []
    candidates = list(preferred or []) + list(range(start, end + 1))
    for port in candidates:
        if len(ports) >= count:
            break
        if port in ports or not start <= port <= end:
            continue
        sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        try:
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            sock.bind(("0.0.0.0", port))
            ports.append(port)
        except OSError:
            pass
        finally:
            sock.close()
    if len(ports) < count:
        raise RuntimeError(f"not enough free TCP ports in {start}-{end}")
    return ports


def node_identity(node: dict[str, Any]) -> str:
    return "|".join(
        [
            str(node.get("id") or ""),
            str(node.get("remote_host") or node.get("ip") or ""),
            str(node.get("remote_port") or ""),
            str(node.get("proto") or ""),
        ]
    )


def rank_key(node: dict[str, Any]) -> tuple[int, int]:
    latency = parse_int(node.get("latency_ms")) or parse_int(node.get("tcp_latency_ms")) or parse_int(node.get("ping_ms")) or 999999
    return latency, -parse_int(node.get("speed_bps"))


def min_uptime_seconds(days: int) -> int:
    return max(0, parse_int(days)) * 86400


def uptime_eligible(node: dict[str, Any], min_days: int) -> bool:
    threshold = min_uptime_seconds(min_days)
    if threshold <= 0:
        return True
    return parse_int(node.get("uptime_seconds")) >= threshold


def filter_uptime_candidates(candidates: list[dict[str, Any]], min_days: int) -> list[dict[str, Any]]:
    if min_days <= 0:
        return candidates
    return [node for node in candidates if uptime_eligible(node, min_days)]


def residential_eligible(node: dict[str, Any]) -> bool:
    return str(node.get("ip_type") or "").strip().lower() == "residential"


def filter_residential_candidates(candidates: list[dict[str, Any]]) -> list[dict[str, Any]]:
    return [node for node in candidates if residential_eligible(node)]


def cleanup_saved_configs(keep: set[Path] | None = None) -> None:
    if not CONFIG_DIR.exists():
        return
    keep_resolved = {path.resolve() for path in (keep or set())}
    for path in CONFIG_DIR.glob("*.ovpn"):
        if path.name.startswith("test_"):
            continue
        if path.resolve() in keep_resolved:
            continue
        try:
            path.unlink()
        except OSError:
            pass


def verified_top_nodes(candidates: list[dict[str, Any]], top: int, workers: int = DEFAULT_TEST_WORKERS) -> tuple[list[dict[str, Any]], int]:
    selected: list[dict[str, Any]] = []
    tested = 0
    seen: set[str] = set()
    worker_count = max(1, min(MAX_TEST_WORKERS, parse_int(workers, DEFAULT_TEST_WORKERS)))
    with concurrent.futures.ThreadPoolExecutor(max_workers=worker_count) as executor:
        for offset in range(0, len(candidates), worker_count):
            batch = list(enumerate(candidates[offset : offset + worker_count], start=offset))
            futures = [executor.submit(test_node, item) for item in batch]
            for future in futures:
                tested += 1
                try:
                    result = future.result()
                except Exception as exc:
                    log(f"candidate probe failed safely: {exc}")
                    result = {"available": False}
                if result.get("available"):
                    key = node_identity(result)
                    if key not in seen:
                        seen.add(key)
                        result["probe_status"] = "verified"
                        result.pop("probe_message", None)
                        selected.append(result)
                progress_bar(f"{PUBLIC_FEATURE_LABEL} probing", tested, len(candidates))
            if len(selected) >= top:
                break
    selected.sort(key=rank_key)
    return selected[:top], tested


def assign_names(
    nodes: list[dict[str, Any]],
    ports: list[int],
    previous_nodes: list[dict[str, Any]] | None = None,
) -> list[dict[str, Any]]:
    counters: dict[tuple[str, str], int] = {}
    selected: list[dict[str, Any]] = []
    ensure_private_dir(CONFIG_DIR)
    generation = f"g{int(time.time()):x}{secrets.token_hex(3)}"
    for idx, node in enumerate(nodes):
        node = dict(node)
        previous = previous_nodes[idx] if previous_nodes and idx < len(previous_nodes) else {}
        country = (node.get("country_short") or "XX").upper()
        label = str(node.get("ip_type_label") or "住宅")
        ip_type = str(node.get("ip_type") or "")
        type_prefix = public_type_prefix(ip_type, label)
        key = (type_prefix, country)
        counters[key] = counters.get(key, 0) + 1
        generated_name = public_node_name(country, label, ip_type, counters[key])
        previous_name = str(previous.get("name") or "")
        node["name"] = previous_name if re.fullmatch(r"[A-Za-z0-9_.-]{1,64}", previous_name) else generated_name
        previous_uuid = str(previous.get("front_uuid") or "")
        try:
            uuid.UUID(previous_uuid)
        except (ValueError, AttributeError):
            previous_uuid = ""
        node["front_uuid"] = previous_uuid or str(uuid.uuid4())
        previous_password = str(previous.get("front_password") or "")
        node["front_password"] = previous_password if 16 <= len(previous_password) <= 256 else secrets.token_urlsafe(18)
        user_prefix = compact_token(PUBLIC_USER_PREFIX, "eg", 8)
        dev_prefix = compact_token(PUBLIC_DEV_PREFIX, "eg", 8)
        generated_user = f"{user_prefix}{idx}-{safe_name(node['front_uuid'][:8])}"
        previous_user = str(previous.get("front_user") or "")
        node["front_user"] = previous_user if re.fullmatch(r"[A-Za-z0-9_.-]{1,64}", previous_user) else generated_user
        generated_tag = public_tag(idx, node["front_uuid"])
        previous_tag = str(previous.get("tag") or "")
        node["tag"] = previous_tag if re.fullmatch(r"[A-Za-z0-9_.-]{1,64}", previous_tag) else generated_tag
        node["listen_port"] = ports[idx]
        node["listen_host"] = "127.0.0.1"
        node["dev"] = f"{dev_prefix}{idx}"
        node["table"] = 220 + idx
        config_path = CONFIG_DIR / f"{generation}-{idx:02d}-{safe_name(node['tag'])}.ovpn"
        secure_write_text(config_path, str(node["config_text"]), mode=0o600)
        node["config_file"] = str(config_path)
        node.pop("config_text", None)
        node.pop("probe_message", None)
        selected.append(node)
    return selected


def validate_refresh_args(args: argparse.Namespace) -> None:
    if not 1 <= parse_int(args.top) <= MAX_TOP_N:
        raise ValueError(f"--top must be in 1-{MAX_TOP_N}")
    if not 1 <= parse_int(args.max_scan) <= MAX_SCAN:
        raise ValueError(f"--max-scan must be in 1-{MAX_SCAN}")
    if parse_int(args.top) > parse_int(args.max_scan):
        raise ValueError("--top may not exceed --max-scan")
    if not 1 <= parse_int(args.workers) <= MAX_TEST_WORKERS:
        raise ValueError(f"--workers must be in 1-{MAX_TEST_WORKERS}")
    if not 1 <= parse_int(args.port_start) <= 65535 or not 1 <= parse_int(args.port_end) <= 65535:
        raise ValueError("proxy ports must be in 1-65535")
    if parse_int(args.port_start) > parse_int(args.port_end):
        raise ValueError("--port-start may not exceed --port-end")
    if parse_int(args.port_end) - parse_int(args.port_start) + 1 < parse_int(args.top):
        raise ValueError("proxy port range is smaller than --top")
    if not 0 <= parse_int(args.min_uptime_days, -1) <= 3650:
        raise ValueError("--min-uptime-days must be in 0-3650")


def _refresh_locked(args: argparse.Namespace) -> int:
    global progress_enabled, silent_log

    progress_enabled = bool(args.progress)
    silent_log = bool(args.progress)

    progress_bar(f"{PUBLIC_FEATURE_LABEL} prepare", 0, 100)
    previous_state = read_json(STATE_FILE, {})
    previous_nodes_raw = previous_state.get("nodes", []) if isinstance(previous_state, dict) else []
    previous_nodes = [node for node in previous_nodes_raw if isinstance(node, dict)]
    cleanup_legacy_logs()
    ensure_auth()
    progress_bar(f"{PUBLIC_FEATURE_LABEL} fetch", 5, 100)
    candidates = fetch_candidates(args.max_scan)
    if not candidates:
        progress_done(f"{PUBLIC_FEATURE_LABEL} failed: no candidates")
        return 1
    candidates.sort(key=lambda n: (parse_int(n.get("ping_ms")) or 999999, -parse_int(n.get("speed_bps"))))
    candidates = filter_uptime_candidates(candidates, args.min_uptime_days)
    if not candidates:
        progress_done(f"{PUBLIC_FEATURE_LABEL} failed: no nodes older than {args.min_uptime_days} days")
        return 1
    candidates = filter_known_vpngate_hosting_candidates(candidates)
    if not candidates:
        progress_done(f"{PUBLIC_FEATURE_LABEL} failed: no non-hosting nodes older than {args.min_uptime_days} days")
        return 1
    # The VPN server address is only a tunnel endpoint.  Verify the actual tunnel
    # egress in test_node instead of rejecting a usable residential exit early.
    test_list = candidates[: max(args.top * 3, args.max_scan)]
    selected_raw, tested_count = verified_top_nodes(test_list, args.top, args.workers)
    available_count = len(selected_raw)
    if not selected_raw:
        progress_done(f"{PUBLIC_FEATURE_LABEL} failed: no usable nodes")
        return 1
    progress_bar(f"{PUBLIC_FEATURE_LABEL} save", 90, 100)
    preferred_ports = [parse_int(node.get("listen_port")) for node in previous_nodes[: len(selected_raw)]]
    ports = choose_free_ports(len(selected_raw), args.port_start, args.port_end, preferred_ports)
    selected = assign_names(selected_raw, ports, previous_nodes)

    def save_selected(state: dict[str, Any]) -> dict[str, Any]:
        cfg = state.get("config")
        if not isinstance(cfg, dict):
            cfg = {}
        cfg.update(
            {
                "top_n": args.top,
                "workers": args.workers,
                "port_start": args.port_start,
                "port_end": args.port_end,
                "front_protocol": normalize_front_protocol(args.front_protocol),
                "min_uptime_days": args.min_uptime_days,
                "ip_type_filter": "residential",
                "updated_at": int(time.time()),
            }
        )
        return {"config": cfg, "nodes": selected, "tested": tested_count, "available": available_count}

    update_state(save_selected)
    cleanup_saved_configs({Path(str(node["config_file"])) for node in selected})
    log(f"selected {len(selected)} egress nodes")
    for node in selected:
        log(
            f"{node['name']} {node.get('ip')}:{node.get('remote_port')} "
            f"lat={node.get('latency_ms')}ms speed={round(parse_int(node.get('speed_bps')) / 1000000, 2)}Mbps "
            f"port={node.get('listen_port')}"
        )
    progress_bar(f"{PUBLIC_FEATURE_LABEL} done", 100, 100)
    progress_done(f"{PUBLIC_FEATURE_LABEL} done: {len(selected)} nodes")
    return 0


def refresh(args: argparse.Namespace) -> int:
    validate_refresh_args(args)
    with file_lock(REFRESH_LOCK_FILE, blocking=False):
        return _refresh_locked(args)


def recv_exact(sock: socket.socket, size: int) -> bytes:
    data = b""
    while len(data) < size:
        chunk = sock.recv(size - len(data))
        if not chunk:
            raise ConnectionError("unexpected disconnect")
        data += chunk
    return data


def check_credentials(username: str, password: str) -> bool:
    state = read_json(STATE_FILE, {})
    cfg = state.get("config", {}) if isinstance(state, dict) else {}
    return secrets.compare_digest(username, str(cfg.get("proxy_user", ""))) and secrets.compare_digest(password, str(cfg.get("proxy_pass", "")))


def socks_reply(code: int) -> bytes:
    return b"\x05" + bytes([code]) + b"\x00\x01\x00\x00\x00\x00\x00\x00"


def create_bound_connection(dev: str, host: str, port: int) -> socket.socket:
    last_error: OSError | None = None
    for af, socktype, proto, _, sa in socket.getaddrinfo(host, port, 0, socket.SOCK_STREAM):
        sock = socket.socket(af, socktype, proto)
        try:
            sock.settimeout(20)
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_BINDTODEVICE, dev.encode("utf-8") + b"\0")
            sock.connect(sa)
            return sock
        except OSError as exc:
            last_error = exc
            sock.close()
    raise last_error or OSError("getaddrinfo returned no addresses")


def relay(left: socket.socket, right: socket.socket) -> None:
    sockets = [left, right]
    while not stop_event.is_set():
        readable, _, errored = select.select(sockets, [], sockets, 120)
        if errored or not readable:
            return
        for source in readable:
            target = right if source is left else left
            data = source.recv(65536)
            if not data:
                return
            target.sendall(data)


def handle_socks_client(client: socket.socket, dev: str) -> None:
    upstream: socket.socket | None = None
    try:
        client.settimeout(30)
        if recv_exact(client, 1) != b"\x05":
            return
        methods_len = recv_exact(client, 1)[0]
        methods = recv_exact(client, methods_len)
        if 2 not in methods:
            client.sendall(b"\x05\xff")
            return
        client.sendall(b"\x05\x02")
        if recv_exact(client, 1) != b"\x01":
            return
        username = recv_exact(client, recv_exact(client, 1)[0]).decode("utf-8", errors="replace")
        password = recv_exact(client, recv_exact(client, 1)[0]).decode("utf-8", errors="replace")
        if not check_credentials(username, password):
            client.sendall(b"\x01\x01")
            return
        client.sendall(b"\x01\x00")
        ver, cmd, _, atyp = recv_exact(client, 4)
        if ver != 5 or cmd != 1:
            client.sendall(socks_reply(7))
            return
        if atyp == 1:
            host = socket.inet_ntoa(recv_exact(client, 4))
        elif atyp == 3:
            host = recv_exact(client, recv_exact(client, 1)[0]).decode("idna")
        elif atyp == 4:
            host = socket.inet_ntop(socket.AF_INET6, recv_exact(client, 16))
        else:
            client.sendall(socks_reply(8))
            return
        port = int.from_bytes(recv_exact(client, 2), "big")
        upstream = create_bound_connection(dev, host, port)
        client.sendall(socks_reply(0))
        relay(client, upstream)
    except Exception:
        try:
            client.sendall(socks_reply(4))
        except OSError:
            pass
    finally:
        try:
            client.close()
        except OSError:
            pass
        if upstream is not None:
            upstream.close()


def start_socks_server(
    host: str,
    port: int,
    dev: str,
    name: str,
    ready: threading.Event | None = None,
    errors: queue.Queue[str] | None = None,
) -> None:
    server: socket.socket | None = None
    try:
        server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        server.bind((host, port))
        server.listen(128)
        server.settimeout(1.0)
        log(f"{name} SOCKS5 listening on {host}:{port} via {dev} (TCP only)")
        if ready is not None:
            ready.set()
        while not stop_event.is_set():
            try:
                client, _ = server.accept()
            except socket.timeout:
                continue
            except OSError:
                if stop_event.is_set():
                    break
                raise
            threading.Thread(target=handle_socks_client, args=(client, dev), daemon=True).start()
    except Exception as exc:
        if errors is not None:
            try:
                errors.put_nowait(str(exc))
            except queue.Full:
                pass
        log(f"{name} SOCKS5 failed: {exc}")
    finally:
        if ready is not None:
            ready.set()
        if server is not None:
            try:
                server.close()
            except OSError:
                pass


def cleanup_route(table: int) -> None:
    subprocess.run(["ip", "rule", "del", "table", str(table)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    subprocess.run(["ip", "route", "flush", "table", str(table)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def setup_route(dev: str, table: int) -> None:
    cleanup_route(table)
    subprocess.run(["ip", "route", "add", "default", "dev", dev, "table", str(table)], check=True)
    subprocess.run(["ip", "rule", "add", "oif", dev, "table", str(table)], check=True)
    for scope in ["all", "default", dev]:
        subprocess.run(["sysctl", "-w", f"net.ipv4.conf.{scope}.rp_filter=2"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def preserve_front_slot(candidate: dict[str, Any], slot: dict[str, Any], config_path: Path) -> dict[str, Any]:
    node = dict(candidate)
    for key in ("name", "front_uuid", "front_password", "front_user", "tag", "listen_port", "listen_host", "dev", "table"):
        if slot.get(key) is not None:
            node[key] = slot[key]
    node["config_file"] = str(config_path)
    node["probe_status"] = "verified"
    node.pop("config_text", None)
    node.pop("probe_message", None)
    return node


def validate_runtime_node(node: Any) -> dict[str, Any]:
    if not isinstance(node, dict):
        raise ValueError("egress state node must be an object")
    validated = dict(node)
    for key in ("name", "tag", "front_user", "dev"):
        value = str(validated.get(key) or "")
        limit = 15 if key == "dev" else 64
        if re.fullmatch(rf"[A-Za-z0-9_.-]{{1,{limit}}}", value) is None:
            raise ValueError(f"unsafe egress state {key}: {value!r}")
    if str(validated.get("listen_host") or "") != "127.0.0.1":
        raise ValueError("egress SOCKS listener must remain on 127.0.0.1")
    listen_port = parse_int(validated.get("listen_port"))
    table = parse_int(validated.get("table"))
    if not 1 <= listen_port <= 65535:
        raise ValueError("invalid egress SOCKS port")
    if not 200 <= table <= 999:
        raise ValueError("unsafe egress route table")

    config_path = Path(str(validated.get("config_file") or ""))
    if config_path.is_symlink() or not config_path.is_file():
        raise ValueError("egress OpenVPN configuration is not a regular file")
    if config_path.resolve().parent != CONFIG_DIR.resolve() or config_path.suffix != ".ovpn":
        raise ValueError("egress OpenVPN configuration escaped the managed directory")
    if config_path.stat().st_size > MAX_OVPN_CONFIG_BYTES:
        raise ValueError("egress OpenVPN configuration is too large")
    config_text = config_path.read_text(encoding="utf-8")
    rebuilt = sanitize_ovpn_config(
        config_text,
        expected_host=str(validated.get("remote_host") or validated.get("ip") or ""),
        expected_port=parse_int(validated.get("remote_port")),
        expected_proto=str(validated.get("proto") or ""),
    )
    if rebuilt != config_text:
        raise ValueError("egress OpenVPN configuration is not in canonical safe form")
    return validated


def save_daemon_state(tunnels: list["Tunnel"]) -> None:
    def mutate(state: dict[str, Any]) -> dict[str, Any]:
        cfg = state.get("config")
        if not isinstance(cfg, dict):
            cfg = {}
        cfg["backend_refreshed_at"] = int(time.time())
        state["config"] = cfg
        state["nodes"] = [tunnel.node for tunnel in tunnels]
        state["available"] = sum(1 for tunnel in tunnels if tunnel.is_running() and tunnel.proxy_running())
        return state

    update_state(mutate)


def replacement_nodes(dead_count: int, tunnels: list["Tunnel"]) -> list[dict[str, Any]]:
    existing = {node_identity(tunnel.node) for tunnel in tunnels}
    state = read_json(STATE_FILE, {})
    cfg = state.get("config", {}) if isinstance(state, dict) else {}
    min_days = parse_int(cfg.get("min_uptime_days"), DEFAULT_MIN_UPTIME_DAYS) if isinstance(cfg, dict) else DEFAULT_MIN_UPTIME_DAYS
    workers = parse_int(cfg.get("workers"), DEFAULT_TEST_WORKERS) if isinstance(cfg, dict) else DEFAULT_TEST_WORKERS
    candidates = [node for node in fetch_candidates(REPLACE_SCAN_MAX) if node_identity(node) not in existing]
    if not candidates:
        return []
    candidates.sort(key=lambda n: (parse_int(n.get("ping_ms")) or 999999, -parse_int(n.get("speed_bps"))))
    candidates = filter_known_vpngate_hosting_candidates(filter_uptime_candidates(candidates, min_days))
    if not candidates:
        return []
    selected, _ = verified_top_nodes(candidates, dead_count, workers)
    return selected


def replace_dead_tunnels(dead_tunnels: list["Tunnel"], all_tunnels: list["Tunnel"]) -> None:
    if not dead_tunnels:
        return
    replacements = replacement_nodes(len(dead_tunnels), all_tunnels)
    if not replacements:
        return
    changed = False
    for tunnel, replacement in zip(dead_tunnels, replacements):
        old_node = tunnel.node
        old_path = Path(str(old_node.get("config_file") or ""))
        try:
            if old_path.resolve().parent != CONFIG_DIR.resolve() or old_path.suffix != ".ovpn":
                raise ValueError("unmanaged old OpenVPN configuration path")
            replacement_config = sanitize_ovpn_config(
                str(replacement.get("config_text") or ""),
                expected_host=str(replacement.get("remote_host") or replacement.get("ip") or ""),
                expected_port=parse_int(replacement.get("remote_port")),
                expected_proto=str(replacement.get("proto") or ""),
            )
            pending_path = secure_temp_text(
                CONFIG_DIR,
                prefix=".replacement-",
                suffix=".ovpn",
                text=replacement_config,
            )
        except Exception as exc:
            log(f"{old_node.get('name')} replacement preparation failed: {exc}")
            continue

        tunnel.stop()
        tunnel.node = preserve_front_slot(replacement, old_node, pending_path)
        tunnel.failed_health_checks = 0
        tunnel.start_failures = 0
        tunnel.next_start_after = 0.0
        tunnel.last_health_check = 0.0
        replacement_started = False
        try:
            replacement_started = tunnel.start(force=True)
            if not replacement_started:
                raise RuntimeError("replacement tunnel failed its startup checks")
            os.replace(pending_path, old_path)
            try:
                old_path.chmod(0o600)
            except OSError:
                pass
            tunnel.node["config_file"] = str(old_path)
            changed = True
        except Exception as exc:
            log(f"{old_node.get('name')} replacement rolled back: {exc}")
            if replacement_started:
                tunnel.stop()
            tunnel.node = old_node
            tunnel.failed_health_checks = 0
            tunnel.start_failures = 0
            tunnel.next_start_after = 0.0
            tunnel.last_health_check = 0.0
            try:
                tunnel.start(force=True)
            except Exception as rollback_exc:
                log(f"{old_node.get('name')} rollback restart failed: {rollback_exc}")
        finally:
            try:
                pending_path.unlink()
            except FileNotFoundError:
                pass
    if changed:
        save_daemon_state(all_tunnels)


class Tunnel:
    def __init__(self, node: dict[str, Any]):
        self.node = node
        self.proc: subprocess.Popen[str] | None = None
        self.proxy_started = False
        self.proxy_thread: threading.Thread | None = None
        self.last_health_check = 0.0
        self.failed_health_checks = 0
        self.start_failures = 0
        self.next_start_after = 0.0

    def is_running(self) -> bool:
        return self.proc is not None and self.proc.poll() is None

    def proxy_running(self) -> bool:
        return self.proxy_thread is not None and self.proxy_thread.is_alive()

    def ensure_proxy(self) -> bool:
        if self.proxy_running():
            self.proxy_started = True
            return True
        ready = threading.Event()
        errors: queue.Queue[str] = queue.Queue(maxsize=1)
        thread = threading.Thread(
            target=start_socks_server,
            args=(
                self.node.get("listen_host", "127.0.0.1"),
                parse_int(self.node["listen_port"]),
                str(self.node["dev"]),
                str(self.node["name"]),
                ready,
                errors,
            ),
            daemon=True,
        )
        self.proxy_thread = thread
        thread.start()
        if not ready.wait(timeout=3):
            self.proxy_started = False
            log(f"{self.node.get('name')} SOCKS5 startup timed out")
            return False
        try:
            error = errors.get_nowait()
        except queue.Empty:
            error = ""
        self.proxy_started = not error and thread.is_alive()
        if not self.proxy_started:
            log(f"{self.node.get('name')} SOCKS5 startup failed: {error or 'server exited'}")
        return self.proxy_started

    def mark_start_failed(self) -> None:
        self.start_failures += 1
        self.next_start_after = time.time() + min(180, 20 * self.start_failures)

    def start(self, force: bool = False) -> bool:
        if self.is_running():
            if self.ensure_proxy():
                return True
            self.stop()
            self.mark_start_failed()
            return False
        if not force and time.time() < self.next_start_after:
            return False
        name = self.node["name"]
        dev = self.node["dev"]
        table = parse_int(self.node["table"])
        log(f"starting {name} on {dev}")
        self.proc = subprocess.Popen(
            openvpn_base_command(str(self.node["config_file"]), dev),
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            encoding="utf-8",
            errors="replace",
        )
        ok, _, tail = wait_openvpn_ready(self.proc, 25)
        if not ok:
            log(f"{name} OpenVPN failed: {tail}")
            stop_process(self.proc)
            self.proc = None
            self.mark_start_failed()
            return False
        setup_route(dev, table)
        ok, message = probe_tunnel_egress(dev, table + HEALTH_PROBE_TABLE_OFFSET, connect_timeout=4, max_time=8)
        if not ok:
            log(f"{name} egress failed after start: {message}")
            self.stop()
            self.mark_start_failed()
            return False
        if not self.ensure_proxy():
            self.stop()
            self.mark_start_failed()
            return False
        self.start_failures = 0
        self.next_start_after = 0.0
        self.failed_health_checks = 0
        self.last_health_check = time.time()
        log(f"{name} ready")
        return True

    def health_due(self, now: float) -> bool:
        return self.is_running() and now - self.last_health_check >= HEALTH_CHECK_INTERVAL

    def check_health(self) -> bool:
        self.last_health_check = time.time()
        if not self.is_running():
            self.failed_health_checks += 1
            return False
        dev = str(self.node.get("dev"))
        table = parse_int(self.node.get("table")) + HEALTH_PROBE_TABLE_OFFSET
        ok, message = probe_tunnel_egress(dev, table, connect_timeout=4, max_time=8)
        if ok:
            self.failed_health_checks = 0
            return True
        self.failed_health_checks += 1
        log(
            f"{self.node.get('name')} health failed "
            f"({self.failed_health_checks}/{HEALTH_FAILURE_THRESHOLD}): {message}"
        )
        return self.failed_health_checks < HEALTH_FAILURE_THRESHOLD

    def restart(self) -> bool:
        self.stop()
        return self.start(force=True)

    def stop(self) -> None:
        cleanup_route(parse_int(self.node.get("table")))
        stop_process(self.proc)
        self.proc = None


def _run_daemon_locked(_: argparse.Namespace) -> int:
    global silent_log

    silent_log = True
    stop_event.clear()
    state = read_json(STATE_FILE, {})
    nodes = state.get("nodes", []) if isinstance(state, dict) else []
    if not nodes:
        raise RuntimeError("no selected egress nodes; run refresh first")
    tunnels = [Tunnel(validate_runtime_node(node)) for node in nodes]

    def handle_signal(signum: int, frame: Any) -> None:
        stop_event.set()

    signal.signal(signal.SIGTERM, handle_signal)
    signal.signal(signal.SIGINT, handle_signal)
    last_replace_attempt = 0.0
    while not stop_event.is_set():
        failed: list[Tunnel] = []
        start_targets = [tunnel for tunnel in tunnels if not tunnel.is_running() or not tunnel.proxy_running()]
        if start_targets:
            with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, min(HEALTH_CHECK_WORKERS, len(start_targets)))) as executor:
                future_map = {executor.submit(tunnel.start): tunnel for tunnel in start_targets}
                for future in concurrent.futures.as_completed(future_map):
                    tunnel = future_map[future]
                    try:
                        if not future.result():
                            failed.append(tunnel)
                    except Exception as exc:
                        log(f"{tunnel.node.get('name')} start error: {exc}")
                        tunnel.stop()
                        failed.append(tunnel)

        now = time.time()
        due = [tunnel for tunnel in tunnels if tunnel.health_due(now)]
        unhealthy: list[Tunnel] = []
        if due:
            with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, min(HEALTH_CHECK_WORKERS, len(due)))) as executor:
                future_map = {executor.submit(tunnel.check_health): tunnel for tunnel in due}
                for future in concurrent.futures.as_completed(future_map):
                    tunnel = future_map[future]
                    try:
                        if not future.result():
                            unhealthy.append(tunnel)
                    except Exception as exc:
                        log(f"{tunnel.node.get('name')} health error: {exc}")
                        unhealthy.append(tunnel)

        for tunnel in unhealthy:
            try:
                if not tunnel.restart():
                    failed.append(tunnel)
            except Exception as exc:
                log(f"{tunnel.node.get('name')} restart error: {exc}")
                tunnel.stop()
                failed.append(tunnel)

        if failed and time.time() - last_replace_attempt >= 60:
            last_replace_attempt = time.time()
            unique_failed = list(dict.fromkeys(failed))
            try:
                replace_dead_tunnels(unique_failed, tunnels)
            except Exception as exc:
                log(f"egress replacement error: {exc}")

        for _ in range(10):
            if stop_event.is_set():
                break
            time.sleep(1)
    for tunnel in tunnels:
        tunnel.stop()
    return 0


def run_daemon(args: argparse.Namespace) -> int:
    with file_lock(DAEMON_LOCK_FILE, blocking=False):
        return _run_daemon_locked(args)


def yaml_quote(value: Any) -> str:
    return json.dumps(str(value), ensure_ascii=False)


def tag_for_node(node: dict[str, Any]) -> str:
    tag = str(node.get("tag") or "")
    if tag:
        return tag
    front_uuid = str(node.get("front_uuid") or secrets.token_hex(4))
    return public_tag(0, front_uuid[:12])


def front_user_for_node(node: dict[str, Any]) -> str:
    return str(node.get("front_user") or node.get("name"))


def front_password_for_node(node: dict[str, Any]) -> str:
    password = str(node.get("front_password") or "")
    if password:
        return password
    return str(node.get("front_uuid") or uuid.uuid4())


def ss2022_key_bytes(method: str) -> int:
    if method == "2022-blake3-aes-128-gcm":
        return 16
    return 32


def ss2022_user_key_for_node(node: dict[str, Any], method: str) -> str:
    seed = f"{front_password_for_node(node)}:{node.get('front_uuid', '')}".encode()
    key = hashlib.sha256(seed).digest()[: ss2022_key_bytes(method)]
    return base64.b64encode(key).decode()


def ss2022_client_password_for_node(node: dict[str, Any], args: argparse.Namespace) -> str:
    user_key = ss2022_user_key_for_node(node, args.ss2022_cipher)
    server_key = str(getattr(args, "ss2022_server_password", "") or "")
    return f"{server_key}:{user_key}" if server_key else user_key


def ss2022_uri_userinfo(method: str, password: str) -> str:
    raw = f"{method}:{password}".encode()
    return base64.urlsafe_b64encode(raw).decode().rstrip("=")


def front_inbound_tag(protocol: str) -> str:
    return {
        "vless": "vless-tcp-reality-in",
        "hy2": "hy2-in",
        "anytls": "anytls-in",
        "ss2022": "ss2022-in",
        "argo": "argo-vless-ws-in",
    }[normalize_front_protocol(protocol)]


def emit_front_protocol(_: argparse.Namespace) -> int:
    print(state_front_protocol())
    return 0


def set_front_protocol(args: argparse.Namespace) -> int:
    protocol = normalize_front_protocol(args.protocol)

    def mutate(state: dict[str, Any]) -> dict[str, Any]:
        cfg = state.get("config")
        if not isinstance(cfg, dict):
            cfg = {}
        cfg["front_protocol"] = protocol
        state["config"] = cfg
        return state

    update_state(mutate)
    print(protocol)
    return 0


def emit_names(_: argparse.Namespace) -> int:
    state = read_json(STATE_FILE, {})
    nodes = state.get("nodes", []) if isinstance(state, dict) else []
    for node in nodes:
        print(node.get("name", ""))
    return 0


def emit_clash(args: argparse.Namespace) -> int:
    state = read_json(STATE_FILE, {})
    protocol = state_front_protocol(state)
    nodes = state.get("nodes", []) if isinstance(state, dict) else []
    for node in nodes:
        print(f"  - name: {yaml_quote(node.get('name'))}")
        if protocol == "vless":
            print("    type: vless")
            print(f"    server: {yaml_quote(args.server)}")
            print(f"    port: {parse_int(args.port)}")
            print(f"    uuid: {yaml_quote(node.get('front_uuid'))}")
            print('    encryption: ""')
            print("    network: tcp")
            print("    tls: true")
            print("    udp: false")
            print("    ip-version: ipv4-prefer")
            print(f"    servername: {yaml_quote(args.sni or args.server)}")
            print("    client-fingerprint: chrome")
            print("    reality-opts:")
            print(f"      public-key: {yaml_quote(args.public_key)}")
            print(f"      short-id: {yaml_quote(args.short_id)}")
        elif protocol == "hy2":
            print("    type: hysteria2")
            print(f"    server: {yaml_quote(args.server)}")
            print(f"    port: {parse_int(args.port)}")
            print(f"    password: {yaml_quote(front_password_for_node(node))}")
            print('    up: "100 Mbps"')
            print('    down: "1000 Mbps"')
            print(f"    sni: {yaml_quote(args.sni or args.server)}")
            print("    skip-cert-verify: false")
            print("    udp: false")
            print("    ip-version: ipv4-prefer")
            print("    alpn:")
            print("      - h3")
            if args.hy2_obfs_enabled == "1" and args.hy2_obfs_password:
                print("    obfs: salamander")
                print(f"    obfs-password: {yaml_quote(args.hy2_obfs_password)}")
        elif protocol == "anytls":
            print("    type: anytls")
            print(f"    server: {yaml_quote(args.server)}")
            print(f"    port: {parse_int(args.port)}")
            print(f"    password: {yaml_quote(front_password_for_node(node))}")
            print("    client-fingerprint: chrome")
            print("    udp: false")
            print(f"    sni: {yaml_quote(args.sni or args.server)}")
            print("    alpn:")
            print("      - h2")
            print("      - http/1.1")
            print("    skip-cert-verify: false")
        elif protocol == "ss2022":
            print("    type: ss")
            print(f"    server: {yaml_quote(args.server)}")
            print(f"    port: {parse_int(args.port)}")
            print(f"    cipher: {yaml_quote(args.ss2022_cipher)}")
            print(f"    password: {yaml_quote(ss2022_client_password_for_node(node, args))}")
            print("    udp: false")
            print("    tfo: true")
            print("    ip-version: ipv4-prefer")
        elif protocol == "argo":
            print("    type: vless")
            print(f"    server: {yaml_quote(args.server)}")
            print(f"    port: {parse_int(args.port)}")
            print(f"    uuid: {yaml_quote(node.get('front_uuid'))}")
            print('    encryption: ""')
            print("    network: ws")
            print("    tls: true")
            print("    udp: false")
            print("    ip-version: ipv4-prefer")
            print(f"    servername: {yaml_quote(args.sni or args.host or args.server)}")
            print("    client-fingerprint: chrome")
            print("    skip-cert-verify: false")
            print("    ws-opts:")
            print(f"      path: {yaml_quote(args.path or '/')}")
            print("      headers:")
            print(f"        Host: {yaml_quote(args.host or args.sni or args.server)}")
    return 0


def emit_uri(args: argparse.Namespace) -> int:
    state = read_json(STATE_FILE, {})
    protocol = state_front_protocol(state)
    nodes = state.get("nodes", []) if isinstance(state, dict) else []
    for node in nodes:
        label = urllib.parse.quote(str(node.get("name", PUBLIC_FEATURE_LABEL)), safe="")
        if protocol == "vless":
            params = {
                "encryption": "none",
                "security": "reality",
                "sni": args.sni or args.server,
                "fp": "chrome",
                "pbk": args.public_key,
                "sid": args.short_id,
                "type": "tcp",
            }
            query = urllib.parse.urlencode(params)
            print(f"vless://{node.get('front_uuid')}@{args.server}:{parse_int(args.port)}?{query}#{label}")
        elif protocol == "hy2":
            params = {
                "sni": args.sni or args.server,
                "insecure": "0",
                "alpn": "h3",
            }
            if args.hy2_obfs_enabled == "1" and args.hy2_obfs_password:
                params["obfs"] = "salamander"
                params["obfs-password"] = args.hy2_obfs_password
            query = urllib.parse.urlencode(params)
            password = urllib.parse.quote(front_password_for_node(node), safe="")
            print(f"hysteria2://{password}@{args.server}:{parse_int(args.port)}?{query}#{label}")
        elif protocol == "anytls":
            params = {
                "sni": args.sni or args.server,
                "insecure": "0",
            }
            query = urllib.parse.urlencode(params)
            password = urllib.parse.quote(front_password_for_node(node), safe="")
            print(f"anytls://{password}@{args.server}:{parse_int(args.port)}/?{query}#{label}")
        elif protocol == "ss2022":
            password = ss2022_client_password_for_node(node, args)
            userinfo = ss2022_uri_userinfo(args.ss2022_cipher, password)
            print(f"ss://{userinfo}@{args.server}:{parse_int(args.port)}#{label}")
        elif protocol == "argo":
            params = {
                "encryption": "none",
                "security": "tls",
                "sni": args.sni or args.host or args.server,
                "fp": "chrome",
                "insecure": "0",
                "allowInsecure": "0",
                "type": "ws",
                "host": args.host or args.sni or args.server,
                "path": args.path or "/",
            }
            query = urllib.parse.urlencode(params)
            print(f"vless://{node.get('front_uuid')}@{args.server}:{parse_int(args.port)}?{query}#{label}")
    return 0


def emit_singbox_users(args: argparse.Namespace) -> int:
    state = read_json(STATE_FILE, {})
    protocol = state_front_protocol(state)
    nodes = state.get("nodes", []) if isinstance(state, dict) else []
    users = []
    for node in nodes:
        if not node.get("name"):
            continue
        if protocol in {"vless", "argo"} and node.get("front_uuid"):
            users.append({"name": front_user_for_node(node), "uuid": str(node.get("front_uuid"))})
        elif protocol in {"hy2", "anytls"}:
            users.append({"name": front_user_for_node(node), "password": front_password_for_node(node)})
        elif protocol == "ss2022":
            users.append(
                {
                    "name": front_user_for_node(node),
                    "password": ss2022_user_key_for_node(node, args.ss2022_cipher),
                }
            )
    print(json.dumps(users, ensure_ascii=False))
    return 0


def emit_singbox_outbounds(_: argparse.Namespace) -> int:
    state = read_json(STATE_FILE, {})
    cfg = state.get("config", {}) if isinstance(state, dict) else {}
    nodes = state.get("nodes", []) if isinstance(state, dict) else []
    outbounds = []
    for node in nodes:
        if not node.get("name") or not node.get("listen_port"):
            continue
        outbounds.append(
            {
                "type": "socks",
                "tag": tag_for_node(node),
                "server": "127.0.0.1",
                "server_port": parse_int(node.get("listen_port")),
                "version": "5",
                "network": "tcp",
                "username": str(cfg.get("proxy_user", "")),
                "password": str(cfg.get("proxy_pass", "")),
            }
        )
    print(json.dumps(outbounds, ensure_ascii=False))
    return 0


def emit_singbox_rules(_: argparse.Namespace) -> int:
    state = read_json(STATE_FILE, {})
    protocol = state_front_protocol(state)
    nodes = state.get("nodes", []) if isinstance(state, dict) else []
    rules = []
    for node in nodes:
        if not node.get("name"):
            continue
        rules.append(
            {
                "inbound": [front_inbound_tag(protocol)],
                "auth_user": [front_user_for_node(node)],
                "action": "route",
                "outbound": tag_for_node(node),
            }
        )
    print(json.dumps(rules, ensure_ascii=False))
    return 0


def status(_: argparse.Namespace) -> int:
    state = read_json(STATE_FILE, {})
    protocol = state_front_protocol(state)
    nodes = state.get("nodes", []) if isinstance(state, dict) else []
    print(f"{PUBLIC_FEATURE_LABEL} front protocol: {protocol}")
    print(f"{PUBLIC_FEATURE_LABEL} nodes: {len(nodes)}")
    for node in nodes:
        speed = round(parse_int(node.get("speed_bps")) / 1000000, 2)
        print(
            f"{node.get('name'):<18} port={node.get('listen_port')} "
            f"{node.get('country_short')} {node.get('ip_type_label')} "
            f"lat={node.get('latency_ms')}ms speed={speed}Mbps "
            f"uptime={format_uptime(node.get('uptime_seconds'))} "
            f"{node.get('ip')}:{node.get('remote_port')}"
        )
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(
        prog="vless-xhttp-reality-self-egress-pool",
        description="Smart egress pool manager",
    )
    sub = parser.add_subparsers(dest="cmd", required=True)
    p_refresh = sub.add_parser("refresh")
    p_refresh.add_argument("--top", type=int, default=DEFAULT_TOP_N)
    p_refresh.add_argument("--max-scan", type=int, default=DEFAULT_MAX_SCAN)
    p_refresh.add_argument("--workers", type=int, default=DEFAULT_TEST_WORKERS)
    p_refresh.add_argument("--port-start", type=int, default=DEFAULT_PORT_START)
    p_refresh.add_argument("--port-end", type=int, default=DEFAULT_PORT_END)
    p_refresh.add_argument("--front-protocol", choices=sorted(FRONT_PROTOCOLS), default=DEFAULT_FRONT_PROTOCOL)
    p_refresh.add_argument("--min-uptime-days", type=int, default=DEFAULT_MIN_UPTIME_DAYS)
    p_refresh.add_argument("--progress", action="store_true")
    p_refresh.set_defaults(func=refresh)
    sub.add_parser("run").set_defaults(func=run_daemon)
    sub.add_parser("names").set_defaults(func=emit_names)
    sub.add_parser("front-protocol").set_defaults(func=emit_front_protocol)
    p_set_front = sub.add_parser("set-front-protocol")
    p_set_front.add_argument("protocol", choices=sorted(FRONT_PROTOCOLS))
    p_set_front.set_defaults(func=set_front_protocol)
    p_clash = sub.add_parser("emit-clash")
    p_clash.add_argument("--server", required=True)
    p_clash.add_argument("--port", type=int, default=443)
    p_clash.add_argument("--sni", default="")
    p_clash.add_argument("--host", default="")
    p_clash.add_argument("--path", default="")
    p_clash.add_argument("--public-key", default="")
    p_clash.add_argument("--short-id", default="")
    p_clash.add_argument("--hy2-obfs-enabled", default="0")
    p_clash.add_argument("--hy2-obfs-password", default="")
    p_clash.add_argument("--ss2022-cipher", default="2022-blake3-aes-256-gcm")
    p_clash.add_argument("--ss2022-server-password", default="")
    p_clash.set_defaults(func=emit_clash)
    p_uri = sub.add_parser("emit-uri")
    p_uri.add_argument("--server", required=True)
    p_uri.add_argument("--port", type=int, default=443)
    p_uri.add_argument("--sni", default="")
    p_uri.add_argument("--host", default="")
    p_uri.add_argument("--path", default="")
    p_uri.add_argument("--public-key", default="")
    p_uri.add_argument("--short-id", default="")
    p_uri.add_argument("--hy2-obfs-enabled", default="0")
    p_uri.add_argument("--hy2-obfs-password", default="")
    p_uri.add_argument("--ss2022-cipher", default="2022-blake3-aes-256-gcm")
    p_uri.add_argument("--ss2022-server-password", default="")
    p_uri.set_defaults(func=emit_uri)
    p_users = sub.add_parser("emit-singbox-users")
    p_users.add_argument("--ss2022-cipher", default="2022-blake3-aes-256-gcm")
    p_users.set_defaults(func=emit_singbox_users)
    sub.add_parser("emit-singbox-outbounds").set_defaults(func=emit_singbox_outbounds)
    sub.add_parser("emit-singbox-rules").set_defaults(func=emit_singbox_rules)
    sub.add_parser("status").set_defaults(func=status)
    args = parser.parse_args()
    if args.cmd == "refresh":
        try:
            validate_refresh_args(args)
        except ValueError as exc:
            parser.error(str(exc))
    ensure_private_dir(DATA_DIR)
    ensure_private_dir(CONFIG_DIR)
    return int(args.func(args) or 0)


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except KeyboardInterrupt:
        raise SystemExit(130)
