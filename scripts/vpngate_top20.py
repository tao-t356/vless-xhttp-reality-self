#!/usr/bin/env python3
from __future__ import annotations

import argparse
import base64
import collections
import concurrent.futures
import contextlib
import csv
import errno
import hashlib
import html
import io
import ipaddress
import json
import math
import os
import queue
import re
import secrets
import selectors
import shlex
import signal
import socket
import ssl
import stat
import struct
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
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
DEFAULT_MIN_UPTIME_DAYS = max(0, min(3650, int(os.environ.get("VPNGATE_TOP_MIN_UPTIME_DAYS", "7"))))
HEALTH_CHECK_INTERVAL = max(10, int(os.environ.get("VPNGATE_TOP_HEALTH_INTERVAL", "60")))
HEALTH_CHECK_WORKERS = max(1, min(16, int(os.environ.get("VPNGATE_TOP_HEALTH_WORKERS", "5"))))
HEALTH_FAILURE_THRESHOLD = max(2, min(10, int(os.environ.get("VPNGATE_TOP_HEALTH_FAILURE_THRESHOLD", "3"))))
START_FAILURE_REPLACE_THRESHOLD = 3
# Keep live tunnel tables (1000..1999) and candidate test tables (2000..2999)
# strictly disjoint from Linux reserved routing tables (0, 253, 254, 255).
RESERVED_ROUTE_TABLES = frozenset({0, 253, 254, 255})
RUNTIME_TABLE_BASE = 1000
TEST_TABLE_BASE = 2000
HEALTH_PROBE_TABLE_OFFSET = 1000
SOCKS_MAX_CONNECTIONS = max(16, int(os.environ.get("EGRESS_POOL_MAX_CONNECTIONS", "256")))
SOCKS_HANDSHAKE_TIMEOUT = 15.0
TUNNEL_DNS_SERVERS = ("1.1.1.1", "8.8.8.8")
TUNNEL_DNS_CACHE_MAX = 2048
IP_CLASSIFY_CACHE_MAX = 4096
IP_CLASSIFY_TTL_SECONDS = 21600.0
IP_CLASSIFY_NEGATIVE_TTL_SECONDS = 300.0
IP_CLASSIFY_429_COOLDOWN_SECONDS = 600.0
CGNAT_NETWORK = ipaddress.ip_network("100.64.0.0/10")
ALLOWED_SS2022_MULTIUSER_CIPHERS = frozenset({"2022-blake3-aes-128-gcm", "2022-blake3-aes-256-gcm"})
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
_ip_classification_cache: collections.OrderedDict[tuple[str, str], tuple[float, dict[str, Any]]] = collections.OrderedDict()
_ip_classification_inflight: dict[tuple[str, str], threading.Event] = {}
_ip_classification_cooldown_until = 0.0
_cred_cache_lock = threading.Lock()
_cred_cache: tuple[int, int, str, str] | None = None
_dns_cache_lock = threading.Lock()
_dns_cache: collections.OrderedDict[tuple[str, str], tuple[float, list[str]]] = collections.OrderedDict()
_socks_connection_slots = threading.BoundedSemaphore(SOCKS_MAX_CONNECTIONS)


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


def read_json(path: Path, default: Any, strict: bool = False) -> Any:
    fd = -1
    try:
        flags = (
            os.O_RDONLY
            | getattr(os, "O_CLOEXEC", 0)
            | getattr(os, "O_NOFOLLOW", 0)
            | getattr(os, "O_NONBLOCK", 0)
        )
        fd = os.open(path, flags)
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode) or info.st_size > MAX_STATE_BYTES:
            os.close(fd)
            fd = -1
            if strict:
                raise ValueError(f"unsafe or oversized JSON file: {path}")
            return default
        handle = os.fdopen(fd, "r", encoding="utf-8")
        fd = -1
        with handle:
            raw = handle.read(MAX_STATE_BYTES + 1)
        if len(raw.encode("utf-8")) > MAX_STATE_BYTES:
            if strict:
                raise ValueError(f"JSON file exceeded size limit: {path}")
            return default
        return json.loads(raw)
    except FileNotFoundError:
        return default
    except (OSError, ValueError, json.JSONDecodeError):
        if fd >= 0:
            try:
                os.close(fd)
            except OSError:
                pass
        if strict:
            raise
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
        current = read_json(STATE_FILE, {}, strict=True)
        if not isinstance(current, dict):
            raise ValueError("existing state file is not a JSON object")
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


def is_allowed_public_ip(address: ipaddress.IPv4Address | ipaddress.IPv6Address) -> bool:
    if isinstance(address, ipaddress.IPv6Address) and address.ipv4_mapped is not None:
        address = address.ipv4_mapped
    if (
        not address.is_global
        or address.is_private
        or address.is_loopback
        or address.is_link_local
        or address.is_multicast
        or address.is_reserved
        or address.is_unspecified
    ):
        return False
    if isinstance(address, ipaddress.IPv4Address) and address in CGNAT_NETWORK:
        return False
    return True


def _validate_https_url(url: str) -> urllib.parse.SplitResult:
    parsed = urllib.parse.urlsplit(url)
    if parsed.scheme.lower() != "https" or not parsed.hostname or parsed.username or parsed.password:
        raise ValueError("only authenticated HTTPS URLs without embedded credentials are allowed")
    host = parsed.hostname.strip().rstrip(".")
    try:
        address = ipaddress.ip_address(host)
    except ValueError:
        validate_remote_host(host)
    else:
        if not is_allowed_public_ip(address):
            raise ValueError("HTTPS target IP must be a public address")
    return parsed


class _SafeHTTPSRedirectHandler(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        _validate_https_url(newurl)
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def _https_opener() -> urllib.request.OpenerDirector:
    ctx = ssl.create_default_context()
    ctx.minimum_version = ssl.TLSVersion.TLSv1_2
    return urllib.request.build_opener(
        urllib.request.ProxyHandler({}),
        _SafeHTTPSRedirectHandler(),
        urllib.request.HTTPSHandler(context=ctx),
    )


def fetch_text(url: str, timeout: int = 18, max_bytes: int = MAX_FETCH_BYTES) -> str:
    _validate_https_url(url)
    if max_bytes <= 0 or max_bytes > MAX_FETCH_BYTES:
        raise ValueError("invalid download size limit")
    req = urllib.request.Request(
        url,
        headers={
            "User-Agent": HTTP_USER_AGENT,
            "Accept": "text/plain,text/html,*/*",
        },
    )
    deadline = time.monotonic() + max(timeout, 5) * 2
    opener = _https_opener()
    chunks: list[bytes] = []
    total = 0
    with opener.open(req, timeout=timeout) as resp:
        _validate_https_url(resp.geturl())
        content_length = parse_int(resp.headers.get("Content-Length"), 0)
        if content_length > max_bytes:
            raise ValueError("download exceeds maximum size")
        while True:
            if stop_event.is_set():
                raise InterruptedError("download interrupted by shutdown")
            if time.monotonic() > deadline:
                raise TimeoutError("download exceeded total deadline")
            chunk = resp.read(min(65536, max_bytes - total + 1))
            if not chunk:
                break
            total += len(chunk)
            if total > max_bytes:
                raise ValueError("download exceeds maximum size")
            chunks.append(chunk)
    return b"".join(chunks).decode("utf-8", errors="replace")


def parse_int(value: Any, default: int = 0) -> int:
    try:
        return int(str(value).replace(",", "").strip())
    except (TypeError, ValueError):
        return default


def parse_float(value: Any, default: float = 0.0) -> float:
    try:
        parsed = float(str(value).replace(",", "").strip())
        return parsed if math.isfinite(parsed) else default
    except (TypeError, ValueError):
        return default


def parse_uptime_seconds(value: Any) -> int:
    raw = str(value or "").replace(",", "").strip()
    if not raw or len(raw) > 128:
        return 0
    max_uptime = 100 * 365 * 86400
    if re.fullmatch(r"\d{1,18}(?:\.\d{1,6})?", raw):
        val = parse_float(raw, 0.0)
        return min(max_uptime, max(0, int(val)))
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
    for amount, unit in re.findall(r"(\d{1,12}(?:\.\d{1,4})?)\s*([A-Za-z]+)", raw):
        multiplier = units.get(unit.lower())
        if multiplier:
            val = parse_float(amount, 0.0) * multiplier
            if math.isfinite(val) and val > 0:
                total = min(max_uptime, total + int(val))
    return total


def parse_api_uptime_seconds(value: Any) -> int:
    raw = str(value or "").replace(",", "").strip()
    if re.fullmatch(r"\d{1,18}(?:\.\d{1,6})?", raw):
        val = parse_float(raw, 0.0) / 1000.0
        return min(100 * 365 * 86400, max(0, int(val)))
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
    type_prefix = public_type_prefix(ip_type, label)
    if PUBLIC_SHOW_IP_TYPE:
        return f"{prefix}-{country.upper()}-{type_prefix}-{index:02d}"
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
            or len(labels) < 2
            or re.fullmatch(r"(?:0x[0-9a-f]+|[0-9.]+)", ascii_host)
            or any(not label or len(label) > 63 for label in labels)
            or any(not re.fullmatch(r"[a-z0-9](?:[a-z0-9-]*[a-z0-9])?", label) for label in labels)
            or not re.fullmatch(r"(?:[a-z]{2,63}|xn--[a-z0-9-]{2,59})", labels[-1])
            or ascii_host in {"localhost", "localhost.localdomain"}
            or ascii_host.endswith((".local", ".internal", ".home.arpa"))
        ):
            raise ValueError("invalid OpenVPN remote hostname")
        return ascii_host
    if not is_allowed_public_ip(address):
        raise ValueError("OpenVPN remote must be a public IP address")
    return address.compressed


def validate_remote_port(value: Any) -> int:
    port = parse_int(value)
    if not 1 <= port <= 65535:
        raise ValueError("OpenVPN remote port must be in 1-65535")
    return port


_PEM_BEGIN_RE = re.compile(
    r"^-----BEGIN (CERTIFICATE|X509 CERTIFICATE|TRUSTED CERTIFICATE|PRIVATE KEY|RSA PRIVATE KEY|EC PRIVATE KEY|ENCRYPTED PRIVATE KEY|OpenVPN tls-crypt-v2 client key)-----$"
)
_PEM_END_RE = re.compile(
    r"^-----END (CERTIFICATE|X509 CERTIFICATE|TRUSTED CERTIFICATE|PRIVATE KEY|RSA PRIVATE KEY|EC PRIVATE KEY|ENCRYPTED PRIVATE KEY|OpenVPN tls-crypt-v2 client key)-----$"
)
_OVPN_STATIC_KEY_BEGIN = "-----BEGIN OpenVPN Static key V1-----"
_OVPN_STATIC_KEY_END = "-----END OpenVPN Static key V1-----"


def _sanitize_inline_block(tag: str, raw_lines: list[str]) -> list[str]:
    """Validate and canonicalize an OpenVPN inline PEM/key block to prevent parser differentials."""
    cleaned: list[str] = []
    for raw in raw_lines:
        stripped = raw.strip()
        if not stripped:
            continue
        if len(stripped) > 100 or not stripped.isascii() or "<" in stripped or ">" in stripped:
            raise ValueError(f"unsafe line inside OpenVPN <{tag}> block")
        if stripped.startswith(("#", ";")):
            continue
        cleaned.append(stripped)
    if not cleaned:
        raise ValueError(f"empty OpenVPN <{tag}> block")
    if tag in {"tls-auth", "tls-crypt"}:
        if cleaned[0] != _OVPN_STATIC_KEY_BEGIN or cleaned[-1] != _OVPN_STATIC_KEY_END or len(cleaned) < 3:
            raise ValueError(f"invalid OpenVPN static key framing in <{tag}>")
        for body_line in cleaned[1:-1]:
            if not re.fullmatch(r"[0-9a-fA-F]{1,64}", body_line):
                raise ValueError(f"invalid hex data inside OpenVPN <{tag}> block")
        return cleaned
    # PEM blocks: ca, cert, key, tls-crypt-v2 (may contain multiple concatenated PEM certs in <ca>)
    idx = 0
    count = 0
    while idx < len(cleaned):
        begin = _PEM_BEGIN_RE.fullmatch(cleaned[idx])
        if not begin:
            raise ValueError(f"invalid PEM header inside OpenVPN <{tag}> block")
        label = begin.group(1)
        idx += 1
        body_count = 0
        while idx < len(cleaned):
            end = _PEM_END_RE.fullmatch(cleaned[idx])
            if end:
                if end.group(1) != label:
                    raise ValueError(f"mismatched PEM footer inside OpenVPN <{tag}> block")
                idx += 1
                break
            if not re.fullmatch(r"[A-Za-z0-9+/=]{1,80}", cleaned[idx]):
                raise ValueError(f"invalid base64 line inside OpenVPN <{tag}> block")
            body_count += 1
            idx += 1
        else:
            raise ValueError(f"unterminated PEM object inside OpenVPN <{tag}> block")
        if body_count == 0:
            raise ValueError(f"empty PEM object inside OpenVPN <{tag}> block")
        count += 1
        if count > 16:
            raise ValueError(f"too many PEM objects inside OpenVPN <{tag}> block")
    return cleaned


def _strip_ovpn_inline_comment(line: str) -> str:
    in_quote = False
    escaped = False
    for i, ch in enumerate(line):
        if escaped:
            escaped = False
            continue
        if ch == "\\" and in_quote:
            escaped = True
            continue
        if ch == '"':
            in_quote = not in_quote
            continue
        if not in_quote and ch in {"#", ";"}:
            return line[:i]
    return line


def _safe_ovpn_tokens(line: str) -> list[str]:
    if len(line) > 200 or "\x00" in line:
        raise ValueError("invalid OpenVPN configuration line")
    stripped = _strip_ovpn_inline_comment(line).strip()
    if not stripped:
        return []
    try:
        tokens = shlex.split(stripped, comments=False, posix=True)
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
                inline_blocks[active_block] = _sanitize_inline_block(active_block, inline_blocks[active_block])
                active_block = ""
                continue
            if "<" in raw_line or ">" in raw_line or len(raw_line) > 120:
                raise ValueError("unsafe content inside OpenVPN inline block")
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
            if directive in passthrough or len(tokens) != 2 or tokens[1].lower() != "server":
                raise ValueError("remote-cert-tls must require a server certificate")
            passthrough[directive] = "remote-cert-tls server"
        elif directive == "key-direction":
            if directive in passthrough or len(tokens) != 2 or tokens[1] not in {"0", "1"}:
                raise ValueError("invalid OpenVPN key-direction")
            passthrough[directive] = f"key-direction {tokens[1]}"
        elif directive == "tls-version-min":
            if directive in passthrough or len(tokens) != 2 or not re.fullmatch(r"1\.[2-3]", tokens[1]):
                raise ValueError("invalid OpenVPN minimum TLS version")
            passthrough[directive] = f"tls-version-min {tokens[1]}"
        elif directive == "explicit-exit-notify":
            if directive in passthrough or len(tokens) not in {1, 2}:
                raise ValueError("invalid OpenVPN explicit-exit-notify")
            if len(tokens) == 2:
                if not re.fullmatch(r"[0-5]", tokens[1]):
                    raise ValueError("invalid OpenVPN explicit-exit-notify")
                passthrough[directive] = f"explicit-exit-notify {tokens[1]}"
            else:
                passthrough[directive] = "explicit-exit-notify"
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

    # OpenVPN 2.6 rejects explicit-exit-notify on TCP profiles.
    if proto != "udp":
        passthrough.pop("explicit-exit-notify", None)
    # Pair legacy cipher with data-ciphers-fallback for OpenVPN 2.6+ compatibility.
    if "cipher" in passthrough and "data-ciphers-fallback" not in passthrough:
        cipher_val = passthrough["cipher"].split()[1]
        passthrough["data-ciphers-fallback"] = f"data-ciphers-fallback {cipher_val}"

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
    for line_out in output:
        if len(line_out.encode("utf-8")) > 200:
            raise ValueError("sanitized OpenVPN line exceeds OpenVPN safe buffer limit")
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
    head = text.lstrip()[:512].lower()
    if "<html" in head or "<!doctype html" in head or "OpenVPN_ConfigData_Base64" not in text:
        return []
    csv.field_size_limit(max(csv.field_size_limit(), 512 * 1024))
    cleaned_lines = [line for line in text.replace("\x00", "").splitlines() if line and not line.startswith("*")]
    if cleaned_lines and cleaned_lines[0].startswith("#"):
        cleaned_lines[0] = cleaned_lines[0][1:]
    if not cleaned_lines:
        return []
    reader = csv.DictReader(io.StringIO("\n".join(cleaned_lines)))
    rows: list[dict[str, str]] = []
    while True:
        try:
            row = next(reader)
        except StopIteration:
            break
        except csv.Error:
            continue
        if isinstance(row, dict) and row.get("OpenVPN_ConfigData_Base64"):
            rows.append(row)
    return rows


def node_from_api_row(row: dict[str, str]) -> dict[str, Any] | None:
    encoded = row.get("OpenVPN_ConfigData_Base64") or ""
    try:
        compact_encoded = "".join(encoded.split())
        if not compact_encoded or len(compact_encoded) > ((MAX_OVPN_CONFIG_BYTES + 2) // 3) * 4:
            return None
        config_text = base64.b64decode(compact_encoded.encode("ascii"), validate=True).decode("utf-8", errors="replace")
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
        "host": host,
        "port": str(port),
        "hid": qs.get("hid", [""])[0],
    }
    if proto == "tcp":
        params["tcp"] = "1"
    else:
        params["udp"] = "1"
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
    if (
        item["is_bogon"]
        or item["is_crawler"]
        or item["is_datacenter"]
        or item["is_tor"]
        or item["is_proxy"]
        or item["is_vpn"]
        or item["is_abuser"]
    ):
        ip_type, label = "hosting", "机房"
    elif item["is_mobile"]:
        ip_type, label = "mobile", "移动"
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
    """Classify one public IP with singleflight deduplication, TTL, and 429 cooldown."""
    global _ip_classification_cooldown_until
    try:
        address = ipaddress.ip_address(ip)
    except ValueError:
        return _classification_result("unknown", "未知")
    if address.version != 4 or not is_allowed_public_ip(address):
        return _classification_result("unknown", "未知")
    api_key = os.environ.get("EGRESS_POOL_IPAPI_KEY", "").strip()
    key_digest = hashlib.sha256(api_key.encode("utf-8")).hexdigest()[:16] if api_key else ""
    cache_key = (address.compressed, key_digest)
    now = time.monotonic()

    wait_event: threading.Event | None = None
    with _ip_classification_lock:
        entry = _ip_classification_cache.get(cache_key)
        if entry is not None:
            expires_at, cached = entry
            if now < expires_at:
                _ip_classification_cache.move_to_end(cache_key)
                return dict(cached)
            _ip_classification_cache.pop(cache_key, None)
        if now < _ip_classification_cooldown_until:
            return _classification_result("unknown", "未知")
        existing_event = _ip_classification_inflight.get(cache_key)
        if existing_event is not None:
            wait_event = existing_event
        else:
            _ip_classification_inflight[cache_key] = threading.Event()

    if wait_event is not None:
        wait_event.wait(timeout=15.0)
        with _ip_classification_lock:
            entry = _ip_classification_cache.get(cache_key)
            if entry is not None and time.monotonic() < entry[0]:
                return dict(entry[1])
        return _classification_result("unknown", "未知")

    try:
        result = _classify_ip_uncached(address.compressed)
    except urllib.error.HTTPError as exc:
        if exc.code == 429:
            with _ip_classification_lock:
                _ip_classification_cooldown_until = time.monotonic() + IP_CLASSIFY_429_COOLDOWN_SECONDS
            log("IP classifier hit HTTP 429; entering cooldown")
        result = _classification_result("unknown", "未知")
    except Exception:
        result = _classification_result("unknown", "未知")
    finally:
        with _ip_classification_lock:
            ev = _ip_classification_inflight.pop(cache_key, None)
            if ev is not None:
                ev.set()

    ttl = (
        IP_CLASSIFY_TTL_SECONDS
        if str(result.get("ip_type") or "").lower() != "unknown"
        else IP_CLASSIFY_NEGATIVE_TTL_SECONDS
    )
    with _ip_classification_lock:
        _ip_classification_cache[cache_key] = (time.monotonic() + ttl, dict(result))
        _ip_classification_cache.move_to_end(cache_key)
        while len(_ip_classification_cache) > IP_CLASSIFY_CACHE_MAX:
            _ip_classification_cache.popitem(last=False)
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
        "--allow-compression",
        "no",
        "--pull-filter",
        "ignore",
        "route-ipv6",
        "--pull-filter",
        "ignore",
        "ifconfig-ipv6",
        "--pull-filter",
        "ignore",
        "route",
        "--pull-filter",
        "ignore",
        "redirect-gateway",
        "--pull-filter",
        "ignore",
        "redirect-private",
        "--pull-filter",
        "ignore",
        "dhcp-option",
        "--pull-filter",
        "ignore",
        "dns",
        "--pull-filter",
        "ignore",
        "setenv",
        "--pull-filter",
        "ignore",
        "setenv-safe",
        "--pull-filter",
        "ignore",
        "compress",
        "--pull-filter",
        "ignore",
        "comp-lzo",
        "--pull-filter",
        "ignore",
        "block-outside-dns",
        "--pull-filter",
        "ignore",
        "block-ipv6",
        "--pull-filter",
        "ignore",
        "sndbuf",
        "--pull-filter",
        "ignore",
        "rcvbuf",
        "--pull-filter",
        "ignore",
        "echo",
        "--pull-filter",
        "accept",
        "ifconfig 10.",
        "--pull-filter",
        "accept",
        "ifconfig 100.",
        "--pull-filter",
        "accept",
        "ifconfig 172.",
        "--pull-filter",
        "accept",
        "ifconfig 192.168.",
        "--pull-filter",
        "reject",
        "ifconfig ",
        "--route-delay",
        "2",
        "--connect-retry-max",
        "1",
        "--connect-timeout",
        "12",
        "--script-security",
        "0",
        "--data-ciphers",
        "AES-256-GCM:AES-128-GCM:CHACHA20-POLY1305:AES-256-CBC:AES-128-CBC:AES-192-GCM:AES-192-CBC",
        "--data-ciphers-fallback",
        "AES-128-CBC",
        "--verb",
        "3",
        "--route-nopull",
    ]
    return command


def wait_openvpn_ready(proc: subprocess.Popen[str], timeout: int) -> tuple[bool, int, str]:
    lines: queue.Queue[str | None] = queue.Queue(maxsize=200)
    drain_only = threading.Event()

    def reader() -> None:
        stream = proc.stdout
        if stream is None:
            return
        try:
            for line in stream:
                if drain_only.is_set():
                    continue
                try:
                    lines.put(line.rstrip(), timeout=0.2)
                except queue.Full:
                    pass
        except (OSError, ValueError):
            pass
        finally:
            if not drain_only.is_set():
                try:
                    lines.put(None, timeout=0.2)
                except queue.Full:
                    pass

    threading.Thread(target=reader, daemon=True).start()
    started = time.monotonic()
    tail = ""
    try:
        while time.monotonic() - started < timeout and not stop_event.is_set():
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
                return True, max(1, int((time.monotonic() - started) * 1000)), tail
            if "auth_failed" in lower or "fatal" in lower or "cannot ioctl" in lower:
                break
        return False, 0, tail
    finally:
        drain_only.set()


def stop_process(proc: subprocess.Popen[str] | None) -> None:
    if proc is None:
        return
    try:
        if proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()
                try:
                    proc.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    pass
    finally:
        if proc.stdout is not None:
            try:
                proc.stdout.close()
            except OSError:
                pass


def validate_route_table(table: int) -> int:
    table_id = parse_int(table, -1)
    if table_id in RESERVED_ROUTE_TABLES or not 200 <= table_id <= 32765:
        raise ValueError(f"unsafe route table id: {table}")
    return table_id


def _set_interface_loose_rp_filter(dev: str) -> None:
    if re.fullmatch(r"[A-Za-z0-9_.-]{1,15}", dev) is None:
        raise ValueError(f"unsafe network device name: {dev!r}")
    sysctl_path = Path(f"/proc/sys/net/ipv4/conf/{dev}/rp_filter")
    try:
        sysctl_path.write_text("2\n", encoding="ascii")
    except OSError:
        subprocess.run(
            ["sysctl", "-w", f"net.ipv4.conf.{dev}.rp_filter=2"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=5,
        )


def cleanup_test_route(table: int) -> None:
    table_id = validate_route_table(table)
    for _ in range(32):
        result = subprocess.run(
            ["ip", "rule", "del", "table", str(table_id)],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=5,
        )
        if result.returncode != 0:
            break
    subprocess.run(
        ["ip", "route", "flush", "table", str(table_id)],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        timeout=5,
    )


def setup_test_route(dev: str, table: int) -> None:
    if re.fullmatch(r"[A-Za-z0-9_.-]{1,15}", dev) is None:
        raise ValueError(f"unsafe network device name: {dev!r}")
    table_id = validate_route_table(table)
    pref = 20000 + table_id
    cleanup_test_route(table_id)
    try:
        subprocess.run(
            ["ip", "route", "add", "default", "dev", dev, "table", str(table_id)],
            check=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.PIPE,
            timeout=5,
        )
        subprocess.run(
            ["ip", "rule", "add", "pref", str(pref), "oif", dev, "table", str(table_id)],
            check=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.PIPE,
            timeout=5,
        )
        _set_interface_loose_rp_filter(dev)
    except Exception:
        cleanup_test_route(table_id)
        raise


def probe_tunnel_egress(
    dev: str,
    table: int,
    connect_timeout: int = 5,
    max_time: int = 10,
    manage_route: bool = True,
) -> tuple[bool, str]:
    try:
        if manage_route:
            setup_test_route(dev, table)
        failures: list[str] = []
        if not HEALTH_PROBE_URLS:
            return False, "no verified HTTPS health endpoints configured"
        for url in HEALTH_PROBE_URLS:
            if stop_event.is_set():
                return False, "interrupted"
            result = subprocess.run(
                [
                    "curl",
                    "-4",
                    "-fsS",
                    "--noproxy",
                    "*",
                    "--proto",
                    "=https",
                    "--proto-redir",
                    "=https",
                    "--max-redirs",
                    "0",
                    "--tlsv1.2",
                    "--max-filesize",
                    "4096",
                    "--connect-timeout",
                    str(connect_timeout),
                    "--max-time",
                    str(max_time),
                    "--interface",
                    dev,
                    "--",
                    url,
                ],
                text=True,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                timeout=max_time + 5,
            )
            output = (result.stdout or result.stderr or "").strip()
            if result.returncode == 0:
                try:
                    address = ipaddress.ip_address(output)
                    if address.version == 4 and is_allowed_public_ip(address):
                        return True, address.compressed
                except ValueError:
                    pass
            failures.append(f"{urllib.parse.urlsplit(url).hostname}: {output[-120:]}")
        return False, "; ".join(failures)[-240:]
    except Exception as exc:
        return False, str(exc)
    finally:
        if manage_route:
            cleanup_test_route(table)


def test_node(args: tuple[int, dict[str, Any]]) -> dict[str, Any]:
    idx, node = args
    host = str(node.get("remote_host") or node.get("ip"))
    port = parse_int(node.get("remote_port"))
    node = dict(node)
    temp_path: Path | None = None
    proc: subprocess.Popen[str] | None = None
    try:
        config_text = sanitize_ovpn_config(
            str(node.get("config_text") or ""),
            expected_host=host,
            expected_port=port,
            expected_proto=str(node.get("proto") or ""),
        )
        node["config_text"] = config_text
        sanitized_host, sanitized_port, sanitized_proto = parse_remote(config_text, host, port, str(node.get("proto") or ""))
        node["tcp_latency_ms"] = tcp_latency(sanitized_host, sanitized_port) if "tcp" in sanitized_proto.lower() else 0
        if "tcp" in sanitized_proto.lower() and node["tcp_latency_ms"] == 0:
            node["available"] = False
            node["handshake_ms"] = 0
            node["probe_message"] = "TCP endpoint unreachable"
            node["latency_ms"] = 0
            return node
        temp_path = secure_temp_text(CONFIG_DIR, prefix=f"test_{idx}_", suffix=".ovpn", text=config_text)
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
            ok, egress_message = probe_tunnel_egress(dev, TEST_TABLE_BASE + (idx % 500))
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
                    if egress_classification.get("country_short"):
                        node["country_short"] = egress_classification["country_short"]
                    if egress_classification.get("country"):
                        node["country"] = egress_classification["country"]
        node["available"] = ok
        node["handshake_ms"] = handshake_ms
        node["probe_message"] = "ok" if ok else (egress_message or tail)
    except Exception as exc:
        node["available"] = False
        node["probe_message"] = str(exc)
    finally:
        stop_process(proc)
        if temp_path is not None:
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
            sock.bind(("127.0.0.1", port))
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


def _positive_latency(value: Any) -> int:
    val = parse_int(value, 0)
    return val if val > 0 else 999999


def rank_key(node: dict[str, Any]) -> tuple[int, int]:
    for field in ("latency_ms", "tcp_latency_ms", "ping_ms"):
        val = parse_int(node.get(field), 0)
        if val > 0:
            return val, -max(0, parse_int(node.get("speed_bps")))
    return 999999, -max(0, parse_int(node.get("speed_bps")))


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


def cleanup_saved_configs(keep: set[Path] | None = None, include_tests: bool = False) -> None:
    if not CONFIG_DIR.exists():
        return
    keep_resolved = {path.resolve() for path in (keep or set())}
    for path in CONFIG_DIR.glob("*.ovpn"):
        if not include_tests and path.name.startswith("test_"):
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
    seen_identities: set[str] = set()
    seen_egress_ips: set[str] = set()
    worker_count = max(1, min(MAX_TEST_WORKERS, parse_int(workers, DEFAULT_TEST_WORKERS)))
    with concurrent.futures.ThreadPoolExecutor(max_workers=worker_count) as executor:
        for offset in range(0, len(candidates), worker_count):
            if stop_event.is_set():
                break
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
                    egress_ip = str(result.get("egress_ip") or "")
                    if key not in seen_identities and (not egress_ip or egress_ip not in seen_egress_ips):
                        seen_identities.add(key)
                        if egress_ip:
                            seen_egress_ips.add(egress_ip)
                        result["probe_status"] = "verified"
                        result.pop("probe_message", None)
                        selected.append(result)
                progress_bar(f"{PUBLIC_FEATURE_LABEL} probing", tested, len(candidates))
            if len(selected) >= top or stop_event.is_set():
                break
    selected.sort(key=rank_key)
    return selected[:top], tested


RESERVED_PRIMARY_USERS = frozenset({"vless", "hy2", "anytls", "argo", "origin"})


def assign_names(
    nodes: list[dict[str, Any]],
    ports: list[int],
    previous_nodes: list[dict[str, Any]] | None = None,
) -> list[dict[str, Any]]:
    counters: dict[tuple[str, str], int] = {}
    used_names: set[str] = set()
    used_uuids: set[str] = set()
    used_users: set[str] = set(RESERVED_PRIMARY_USERS)
    used_tags: set[str] = set()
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
        previous_name = str(previous.get("name") or "")
        if re.fullmatch(r"[A-Za-z0-9_.-]{1,64}", previous_name) and previous_name not in used_names:
            chosen_name = previous_name
        else:
            while True:
                counters[key] = counters.get(key, 0) + 1
                candidate_name = public_node_name(country, label, ip_type, counters[key])
                if candidate_name not in used_names:
                    chosen_name = candidate_name
                    break
        used_names.add(chosen_name)
        node["name"] = chosen_name

        previous_uuid = str(previous.get("front_uuid") or "")
        try:
            uuid.UUID(previous_uuid)
        except (ValueError, AttributeError):
            previous_uuid = ""
        chosen_uuid = previous_uuid if previous_uuid and previous_uuid not in used_uuids else str(uuid.uuid4())
        while chosen_uuid in used_uuids:
            chosen_uuid = str(uuid.uuid4())
        used_uuids.add(chosen_uuid)
        node["front_uuid"] = chosen_uuid

        previous_password = str(previous.get("front_password") or "")
        if (
            16 <= len(previous_password) <= 256
            and previous_password.isascii()
            and not any(c.isspace() or ord(c) < 33 or ord(c) == 127 for c in previous_password)
        ):
            node["front_password"] = previous_password
        else:
            node["front_password"] = secrets.token_urlsafe(18)

        user_prefix = compact_token(PUBLIC_USER_PREFIX, "eg", 8)
        dev_prefix = compact_token(PUBLIC_DEV_PREFIX, "eg", 8)
        generated_user = f"{user_prefix}{idx}-{safe_name(node['front_uuid'][:8])}"
        previous_user = str(previous.get("front_user") or "")
        if re.fullmatch(r"[A-Za-z0-9_.-]{1,64}", previous_user) and previous_user not in used_users:
            chosen_user = previous_user
        else:
            chosen_user = generated_user
            while chosen_user in used_users:
                chosen_user = f"{user_prefix}{idx}-{secrets.token_hex(4)}"
        used_users.add(chosen_user)
        node["front_user"] = chosen_user

        generated_tag = public_tag(idx, node["front_uuid"])
        previous_tag = str(previous.get("tag") or "")
        if re.fullmatch(r"[A-Za-z0-9_.-]{1,64}", previous_tag) and previous_tag not in used_tags:
            chosen_tag = previous_tag
        else:
            chosen_tag = generated_tag
            while chosen_tag in used_tags:
                chosen_tag = public_tag(idx, secrets.token_hex(5))
        used_tags.add(chosen_tag)
        node["tag"] = chosen_tag

        node["listen_port"] = ports[idx]
        node["listen_host"] = "127.0.0.1"
        node["dev"] = f"{dev_prefix}{idx}"
        node["table"] = RUNTIME_TABLE_BASE + idx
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
    if not 1024 <= parse_int(args.port_start) <= 65535 or not 1024 <= parse_int(args.port_end) <= 65535:
        raise ValueError("proxy ports must be in 1024-65535")
    if parse_int(args.port_start) > parse_int(args.port_end):
        raise ValueError("--port-start may not exceed --port-end")
    if parse_int(args.port_end) - parse_int(args.port_start) + 1 < parse_int(args.top):
        raise ValueError("proxy port range is smaller than --top")
    if not 0 <= parse_int(args.min_uptime_days, -1) <= 3650:
        raise ValueError("--min-uptime-days must be in 0-3650")


def _refresh_locked(args: argparse.Namespace) -> int:
    global progress_enabled, silent_log

    prev_progress = progress_enabled
    prev_silent = silent_log
    progress_enabled = bool(args.progress)
    silent_log = bool(args.progress)
    try:
        progress_bar(f"{PUBLIC_FEATURE_LABEL} prepare", 0, 100)
        previous_state = read_json(STATE_FILE, {})
        previous_nodes_raw = previous_state.get("nodes", []) if isinstance(previous_state, dict) else []
        previous_nodes = [node for node in previous_nodes_raw if isinstance(node, dict)]
        cleanup_legacy_logs()
        cleanup_saved_configs(
            {Path(str(n["config_file"])) for n in previous_nodes if n.get("config_file")},
            include_tests=True,
        )
        progress_bar(f"{PUBLIC_FEATURE_LABEL} fetch", 5, 100)
        candidates = fetch_candidates(args.max_scan)
        if not candidates:
            progress_done(f"{PUBLIC_FEATURE_LABEL} failed: no candidates")
            return 1
        candidates.sort(key=lambda n: (_positive_latency(n.get("ping_ms")), -max(0, parse_int(n.get("speed_bps")))))
        candidates = filter_uptime_candidates(candidates, args.min_uptime_days)
        if not candidates:
            progress_done(f"{PUBLIC_FEATURE_LABEL} failed: no nodes older than {args.min_uptime_days} days")
            return 1
        candidates = filter_known_vpngate_hosting_candidates(candidates)
        if not candidates:
            progress_done(f"{PUBLIC_FEATURE_LABEL} failed: no non-hosting nodes older than {args.min_uptime_days} days")
            return 1
        test_list = candidates[: max(args.top * 3, args.max_scan)]
        selected_raw, tested_count = verified_top_nodes(test_list, args.top, args.workers)
        available_count = len(selected_raw)
        if not selected_raw:
            progress_done(f"{PUBLIC_FEATURE_LABEL} failed: no usable nodes")
            return 1
        progress_bar(f"{PUBLIC_FEATURE_LABEL} save", 90, 100)
        ensure_auth()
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

        try:
            update_state(save_selected)
        except Exception:
            for node in selected:
                try:
                    Path(str(node["config_file"])).unlink()
                except OSError:
                    pass
            raise
        cleanup_saved_configs({Path(str(node["config_file"])) for node in selected}, include_tests=True)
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
    finally:
        progress_enabled = prev_progress
        silent_log = prev_silent


def refresh(args: argparse.Namespace) -> int:
    ensure_private_dir(DATA_DIR)
    ensure_private_dir(CONFIG_DIR)
    validate_refresh_args(args)
    with file_lock(REFRESH_LOCK_FILE, blocking=False):
        return _refresh_locked(args)


class _SocksError(Exception):
    def __init__(self, reply_code: int, message: str = ""):
        super().__init__(message)
        self.reply_code = reply_code


def recv_exact(sock: socket.socket, size: int, deadline: float | None = None) -> bytes:
    data = bytearray()
    while len(data) < size:
        if deadline is not None:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise TimeoutError("SOCKS5 handshake deadline exceeded")
            sock.settimeout(min(remaining, SOCKS_HANDSHAKE_TIMEOUT))
        chunk = sock.recv(size - len(data))
        if not chunk:
            raise ConnectionError("unexpected disconnect")
        data.extend(chunk)
    return bytes(data)


def check_credentials(username: str, password: str) -> bool:
    global _cred_cache
    if not isinstance(username, str) or not isinstance(password, str) or not username or not password:
        return False
    expected_user = ""
    expected_pass = ""
    try:
        st = STATE_FILE.lstat()
        with _cred_cache_lock:
            if _cred_cache is not None and _cred_cache[0] == st.st_mtime_ns and _cred_cache[1] == st.st_ino:
                expected_user, expected_pass = _cred_cache[2], _cred_cache[3]
            else:
                state = read_json(STATE_FILE, {})
                cfg = state.get("config", {}) if isinstance(state, dict) else {}
                raw_user = cfg.get("proxy_user") if isinstance(cfg, dict) else None
                raw_pass = cfg.get("proxy_pass") if isinstance(cfg, dict) else None
                if isinstance(raw_user, str) and isinstance(raw_pass, str) and raw_user and raw_pass:
                    expected_user, expected_pass = raw_user, raw_pass
                    _cred_cache = (st.st_mtime_ns, st.st_ino, expected_user, expected_pass)
                else:
                    _cred_cache = None
    except OSError:
        with _cred_cache_lock:
            _cred_cache = None
        return False
    if not expected_user or not expected_pass:
        return False
    return secrets.compare_digest(username, expected_user) and secrets.compare_digest(password, expected_pass)


def socks_reply(code: int, bind_host: str = "0.0.0.0", bind_port: int = 0) -> bytes:
    try:
        addr = ipaddress.ip_address(bind_host)
    except ValueError:
        addr = ipaddress.IPv4Address("0.0.0.0")
    port_bytes = struct.pack("!H", max(0, min(65535, int(bind_port))))
    if addr.version == 6:
        return b"\x05" + bytes([code]) + b"\x00\x04" + addr.packed + port_bytes
    return b"\x05" + bytes([code]) + b"\x00\x01" + addr.packed + port_bytes


def _encode_dns_query(domain: str, txid: int) -> bytes:
    labels = domain.rstrip(".").encode("ascii").split(b".")
    qname = bytearray()
    for label in labels:
        if not label or len(label) > 63:
            raise ValueError("invalid DNS label")
        qname.append(len(label))
        qname.extend(label)
    qname.append(0)
    header = struct.pack("!HHHHHH", txid, 0x0100, 1, 0, 0, 0)
    return header + bytes(qname) + struct.pack("!HH", 1, 1)  # QTYPE=A, QCLASS=IN


def _skip_dns_name(packet: bytes, offset: int) -> int:
    jumped = 0
    while offset < len(packet):
        length = packet[offset]
        if length == 0:
            return offset + 1
        if (length & 0xC0) == 0xC0:
            if offset + 1 >= len(packet):
                raise ValueError("truncated DNS pointer")
            return offset + 2
        offset += 1 + length
        jumped += 1
        if jumped > 128:
            raise ValueError("DNS name loop")
    raise ValueError("truncated DNS name")


def _parse_dns_a_response(packet: bytes, txid: int) -> tuple[list[str], int]:
    if len(packet) < 12:
        raise ValueError("short DNS response")
    resp_id, flags, qdcount, ancount, _, _ = struct.unpack("!HHHHHH", packet[:12])
    if resp_id != txid or (flags & 0x8000) == 0:
        raise ValueError("unexpected DNS response")
    rcode = flags & 0x0F
    if rcode != 0:
        return [], 0
    offset = 12
    for _ in range(qdcount):
        offset = _skip_dns_name(packet, offset) + 4
        if offset > len(packet):
            raise ValueError("truncated DNS question")
    ips: list[str] = []
    min_ttl = 300
    for _ in range(ancount):
        offset = _skip_dns_name(packet, offset)
        if offset + 10 > len(packet):
            break
        rtype, rclass, ttl, rdlength = struct.unpack("!HHIH", packet[offset : offset + 10])
        offset += 10
        if offset + rdlength > len(packet):
            break
        if rtype == 1 and rclass == 1 and rdlength == 4:
            ip_str = socket.inet_ntoa(packet[offset : offset + 4])
            if ip_str not in ips:
                ips.append(ip_str)
            if ttl > 0:
                min_ttl = min(min_ttl, ttl)
        offset += rdlength
    return ips, max(30, min(min_ttl, 300))


def resolve_ipv4_via_dev(dev: str, host: str, timeout: float = 4.0) -> list[str]:
    """Resolve domain A records directly through the OpenVPN TUN interface to avoid host DNS leaks."""
    ascii_host = host.strip().rstrip(".").encode("idna").decode("ascii").lower()
    if not ascii_host or len(ascii_host) > 253:
        raise _SocksError(4, "invalid hostname")
    cache_key = (dev, ascii_host)
    now = time.monotonic()
    with _dns_cache_lock:
        cached = _dns_cache.get(cache_key)
        if cached is not None:
            if now < cached[0]:
                _dns_cache.move_to_end(cache_key)
                return list(cached[1])
            _dns_cache.pop(cache_key, None)

    last_exc: Exception | None = None
    for dns_server in TUNNEL_DNS_SERVERS:
        txid = secrets.randbits(16)
        try:
            query = _encode_dns_query(ascii_host, txid)
        except ValueError as exc:
            raise _SocksError(4, str(exc)) from exc
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        try:
            sock.settimeout(timeout)
            if hasattr(socket, "SO_BINDTODEVICE"):
                sock.setsockopt(socket.SOL_SOCKET, socket.SO_BINDTODEVICE, dev.encode("utf-8") + b"\0")
            sock.sendto(query, (dns_server, 53))
            packet, _ = sock.recvfrom(4096)
            ips, ttl = _parse_dns_a_response(packet, txid)
            if ips:
                with _dns_cache_lock:
                    _dns_cache[cache_key] = (time.monotonic() + ttl, list(ips))
                    _dns_cache.move_to_end(cache_key)
                    while len(_dns_cache) > TUNNEL_DNS_CACHE_MAX:
                        _dns_cache.popitem(last=False)
                return ips
        except (OSError, ValueError) as exc:
            last_exc = exc
        finally:
            sock.close()
    raise _SocksError(4, f"tunnel DNS lookup failed: {last_exc or 'no A records'}")


def _map_oserror_to_socks_reply(exc: OSError) -> int:
    code = exc.errno
    if code == errno.ECONNREFUSED:
        return 5
    if code in {errno.ENETUNREACH, errno.ENETDOWN}:
        return 3
    if code in {errno.EHOSTUNREACH, errno.ETIMEDOUT}:
        return 4
    return 1


def create_bound_connection(dev: str, host: str, port: int) -> socket.socket:
    if not 1 <= port <= 65535:
        raise _SocksError(2, "invalid destination port")
    addresses: list[str] = []
    try:
        literal = ipaddress.ip_address(host)
    except ValueError:
        resolved = resolve_ipv4_via_dev(dev, host)
        for ip_str in resolved:
            addr = ipaddress.ip_address(ip_str)
            if not is_allowed_public_ip(addr):
                raise _SocksError(2, "destination IP denied by ruleset")
            addresses.append(addr.compressed)
    else:
        if not is_allowed_public_ip(literal):
            raise _SocksError(2, "destination IP denied by ruleset")
        if literal.version == 6:
            if literal.ipv4_mapped is not None and is_allowed_public_ip(literal.ipv4_mapped):
                addresses.append(literal.ipv4_mapped.compressed)
            else:
                raise _SocksError(8, "IPv6 tunnel egress is not enabled")
        else:
            addresses.append(literal.compressed)

    if not addresses:
        raise _SocksError(4, "no destination addresses")

    last_error: OSError | None = None
    deadline = time.monotonic() + 20.0
    for target_ip in addresses[:3]:
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            break
        sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        try:
            sock.settimeout(min(10.0, remaining))
            if hasattr(socket, "SO_BINDTODEVICE"):
                sock.setsockopt(socket.SOL_SOCKET, socket.SO_BINDTODEVICE, dev.encode("utf-8") + b"\0")
            sock.connect((target_ip, port))
            return sock
        except OSError as exc:
            last_error = exc
            sock.close()
    if last_error is not None:
        raise _SocksError(_map_oserror_to_socks_reply(last_error), str(last_error)) from last_error
    raise _SocksError(4, "connection timed out")


def relay(left: socket.socket, right: socket.socket, local_stop: threading.Event | None = None) -> None:
    """Bidirectional TCP relay using selectors (epoll on Linux) with proper half-close handling."""
    left.settimeout(30.0)
    right.settimeout(30.0)
    sel = selectors.DefaultSelector()
    open_readers: set[socket.socket] = {left, right}
    sel.register(left, selectors.EVENT_READ, right)
    sel.register(right, selectors.EVENT_READ, left)
    last_activity = time.monotonic()
    idle_limit = 120.0
    try:
        while open_readers and not stop_event.is_set() and (local_stop is None or not local_stop.is_set()):
            events = sel.select(timeout=1.0)
            if not events:
                if time.monotonic() - last_activity >= idle_limit:
                    return
                continue
            last_activity = time.monotonic()
            for key, _ in events:
                source: socket.socket = key.fileobj  # type: ignore[assignment]
                target: socket.socket = key.data
                try:
                    data = source.recv(65536)
                except OSError:
                    return
                if not data:
                    try:
                        sel.unregister(source)
                    except (KeyError, ValueError):
                        pass
                    open_readers.discard(source)
                    try:
                        target.shutdown(socket.SHUT_WR)
                    except OSError:
                        pass
                    continue
                try:
                    target.sendall(data)
                except OSError:
                    return
    finally:
        sel.close()


def handle_socks_client(client: socket.socket, dev: str, local_stop: threading.Event | None = None) -> None:
    upstream: socket.socket | None = None
    try:
        deadline = time.monotonic() + SOCKS_HANDSHAKE_TIMEOUT
        client.settimeout(SOCKS_HANDSHAKE_TIMEOUT)
        # Phase 1: SOCKS5 greeting & RFC 1929 authentication (never emit request-phase replies here).
        if recv_exact(client, 1, deadline) != b"\x05":
            return
        methods_len = recv_exact(client, 1, deadline)[0]
        if methods_len == 0:
            return
        methods = recv_exact(client, methods_len, deadline)
        if 2 not in methods:
            client.sendall(b"\x05\xff")
            return
        client.sendall(b"\x05\x02")
        if recv_exact(client, 1, deadline) != b"\x01":
            return
        ulen = recv_exact(client, 1, deadline)[0]
        username = recv_exact(client, ulen, deadline).decode("utf-8", errors="replace") if ulen else ""
        plen = recv_exact(client, 1, deadline)[0]
        password = recv_exact(client, plen, deadline).decode("utf-8", errors="replace") if plen else ""
        if ulen == 0 or plen == 0 or not check_credentials(username, password):
            client.sendall(b"\x01\x01")
            return
        client.sendall(b"\x01\x00")

        # Phase 2: SOCKS5 request & upstream connect (emit exact RFC 1928 reply codes on error).
        try:
            ver, cmd, rsv, atyp = recv_exact(client, 4, deadline)
            if ver != 5 or rsv != 0:
                client.sendall(socks_reply(1))
                return
            if cmd != 1:
                client.sendall(socks_reply(7))
                return
            if atyp == 1:
                host = socket.inet_ntoa(recv_exact(client, 4, deadline))
            elif atyp == 3:
                dlen = recv_exact(client, 1, deadline)[0]
                if dlen == 0:
                    client.sendall(socks_reply(4))
                    return
                host = recv_exact(client, dlen, deadline).decode("utf-8", errors="strict")
            elif atyp == 4:
                host = socket.inet_ntop(socket.AF_INET6, recv_exact(client, 16, deadline))
            else:
                client.sendall(socks_reply(8))
                return
            port = int.from_bytes(recv_exact(client, 2, deadline), "big")
            upstream = create_bound_connection(dev, host, port)
        except _SocksError as exc:
            try:
                client.sendall(socks_reply(exc.reply_code))
            except OSError:
                pass
            return
        except UnicodeError:
            try:
                client.sendall(socks_reply(4))
            except OSError:
                pass
            return
        except (OSError, TimeoutError):
            try:
                client.sendall(socks_reply(4))
            except OSError:
                pass
            return

        # Phase 3: Established stream (NEVER send SOCKS5 bytes after reply 0).
        try:
            bind_host, bind_port = upstream.getsockname()[:2]
        except OSError:
            bind_host, bind_port = "0.0.0.0", 0
        client.sendall(socks_reply(0, str(bind_host), int(bind_port)))
        relay(client, upstream, local_stop=local_stop)
    except (OSError, ConnectionError, TimeoutError):
        pass
    finally:
        try:
            client.close()
        except OSError:
            pass
        if upstream is not None:
            try:
                upstream.close()
            except OSError:
                pass
        _socks_connection_slots.release()


def start_socks_server(
    host: str,
    port: int,
    dev: str,
    name: str,
    ready: threading.Event | None = None,
    errors: queue.Queue[str] | None = None,
    local_stop: threading.Event | None = None,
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
        while not stop_event.is_set() and (local_stop is None or not local_stop.is_set()):
            try:
                client, _ = server.accept()
            except socket.timeout:
                continue
            except OSError:
                if stop_event.is_set() or (local_stop is not None and local_stop.is_set()):
                    break
                raise
            if not _socks_connection_slots.acquire(blocking=False):
                try:
                    client.close()
                except OSError:
                    pass
                continue
            try:
                threading.Thread(
                    target=handle_socks_client,
                    args=(client, dev, local_stop),
                    daemon=True,
                ).start()
            except RuntimeError:
                _socks_connection_slots.release()
                try:
                    client.close()
                except OSError:
                    pass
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
    cleanup_test_route(table)


def setup_route(dev: str, table: int) -> None:
    setup_test_route(dev, table)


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
    if not 1024 <= listen_port <= 65535:
        raise ValueError("invalid egress SOCKS port (must be 1024-65535)")
    if table in RESERVED_ROUTE_TABLES or not (200 <= table <= 252 or RUNTIME_TABLE_BASE <= table <= RUNTIME_TABLE_BASE + 999):
        raise ValueError(f"unsafe egress route table: {table}")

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
    candidates.sort(key=lambda n: (_positive_latency(n.get("ping_ms")), -max(0, parse_int(n.get("speed_bps")))))
    candidates = filter_known_vpngate_hosting_candidates(filter_uptime_candidates(candidates, min_days))
    if not candidates:
        return []
    selected, _ = verified_top_nodes(candidates, dead_count, workers)
    return selected


def replace_dead_tunnels(dead_tunnels: list["Tunnel"], all_tunnels: list["Tunnel"]) -> None:
    if not dead_tunnels or stop_event.is_set():
        return
    replacements = replacement_nodes(len(dead_tunnels), all_tunnels)
    if not replacements or stop_event.is_set():
        return
    generation = f"r{int(time.time()):x}{secrets.token_hex(3)}"
    old_paths_to_remove: list[Path] = []
    changed = False
    for idx, (tunnel, replacement) in enumerate(zip(dead_tunnels, replacements)):
        if stop_event.is_set():
            break
        old_node = tunnel.node
        old_path = Path(str(old_node.get("config_file") or ""))
        new_path: Path | None = None
        try:
            if old_path.is_symlink() or old_path.resolve().parent != CONFIG_DIR.resolve() or old_path.suffix != ".ovpn":
                raise ValueError("unmanaged old OpenVPN configuration path")
            replacement_config = sanitize_ovpn_config(
                str(replacement.get("config_text") or ""),
                expected_host=str(replacement.get("remote_host") or replacement.get("ip") or ""),
                expected_port=parse_int(replacement.get("remote_port")),
                expected_proto=str(replacement.get("proto") or ""),
            )
            tag_safe = safe_name(str(old_node.get("tag") or f"slot{idx}"))
            new_path = CONFIG_DIR / f"{generation}-{idx:02d}-{tag_safe}.ovpn"
            secure_write_text(new_path, replacement_config, mode=0o600)
        except Exception as exc:
            log(f"{old_node.get('name')} replacement preparation failed: {exc}")
            if new_path is not None:
                try:
                    new_path.unlink()
                except OSError:
                    pass
            continue

        tunnel.stop()
        tunnel.node = preserve_front_slot(replacement, old_node, new_path)
        tunnel.failed_health_checks = 0
        tunnel.start_failures = 0
        tunnel.next_start_after = 0.0
        tunnel.last_health_check = 0.0
        try:
            if not tunnel.start(force=True):
                raise RuntimeError("replacement tunnel failed its startup checks")
            changed = True
            if old_path != new_path:
                old_paths_to_remove.append(old_path)
        except Exception as exc:
            log(f"{old_node.get('name')} replacement rolled back: {exc}")
            tunnel.stop()
            try:
                new_path.unlink()
            except OSError:
                pass
            tunnel.node = old_node
            tunnel.failed_health_checks = 0
            tunnel.start_failures = 0
            tunnel.next_start_after = 0.0
            tunnel.last_health_check = 0.0
            try:
                tunnel.start(force=True)
            except Exception as rollback_exc:
                log(f"{old_node.get('name')} rollback restart failed: {rollback_exc}")
    if changed:
        save_daemon_state(all_tunnels)
        for old_path in old_paths_to_remove:
            try:
                if not old_path.is_symlink() and old_path.resolve().parent == CONFIG_DIR.resolve():
                    old_path.unlink()
            except OSError:
                pass


class Tunnel:
    def __init__(self, node: dict[str, Any]):
        self.node = node
        self.proc: subprocess.Popen[str] | None = None
        self.proxy_started = False
        self.proxy_thread: threading.Thread | None = None
        self.proxy_stop_event = threading.Event()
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
        self.proxy_stop_event = threading.Event()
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
                self.proxy_stop_event,
            ),
            daemon=True,
        )
        self.proxy_thread = thread
        thread.start()
        if not ready.wait(timeout=3):
            self.proxy_stop_event.set()
            self.proxy_started = False
            log(f"{self.node.get('name')} SOCKS5 startup timed out")
            return False
        try:
            error = errors.get_nowait()
        except queue.Empty:
            error = ""
        self.proxy_started = not error and thread.is_alive()
        if not self.proxy_started:
            self.proxy_stop_event.set()
            log(f"{self.node.get('name')} SOCKS5 startup failed: {error or 'server exited'}")
        return self.proxy_started

    def mark_start_failed(self) -> None:
        self.start_failures += 1
        self.next_start_after = time.monotonic() + min(180.0, 20.0 * self.start_failures)

    def in_backoff(self) -> bool:
        return time.monotonic() < self.next_start_after

    def start(self, force: bool = False) -> bool:
        if self.is_running():
            if self.ensure_proxy():
                return True
            self.stop()
            self.mark_start_failed()
            return False
        if not force and self.in_backoff():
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
        try:
            ok, _, tail = wait_openvpn_ready(self.proc, 25)
            if not ok:
                log(f"{name} OpenVPN failed: {tail}")
                stop_process(self.proc)
                self.proc = None
                self.mark_start_failed()
                return False
            setup_route(dev, table)
            ok, message = probe_tunnel_egress(dev, table, connect_timeout=4, max_time=8, manage_route=False)
            if not ok:
                log(f"{name} egress failed after start: {message}")
                self.stop()
                self.mark_start_failed()
                return False
            if not self.ensure_proxy():
                self.stop()
                self.mark_start_failed()
                return False
        except Exception:
            self.stop()
            self.mark_start_failed()
            raise
        self.start_failures = 0
        self.next_start_after = 0.0
        self.failed_health_checks = 0
        self.last_health_check = time.monotonic()
        log(f"{name} ready")
        return True

    def health_due(self, now: float) -> bool:
        return self.is_running() and now - self.last_health_check >= HEALTH_CHECK_INTERVAL

    def check_health(self) -> bool:
        self.last_health_check = time.monotonic()
        if not self.is_running() or not self.proxy_running():
            self.failed_health_checks += 1
            return False
        dev = str(self.node.get("dev"))
        table = parse_int(self.node.get("table"))
        ok, message = probe_tunnel_egress(dev, table, connect_timeout=4, max_time=8, manage_route=False)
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
        self.proxy_stop_event.set()
        if self.proxy_thread is not None and self.proxy_thread.is_alive():
            self.proxy_thread.join(timeout=3.0)
        self.proxy_thread = None
        self.proxy_started = False
        try:
            cleanup_route(parse_int(self.node.get("table")))
        except ValueError:
            pass
        stop_process(self.proc)
        self.proc = None


def _run_daemon_locked(_: argparse.Namespace) -> int:
    stop_event.clear()
    state = read_json(STATE_FILE, {})
    nodes = state.get("nodes", []) if isinstance(state, dict) else []
    if not nodes:
        raise RuntimeError("no selected egress nodes; run refresh first")
    validated_nodes = [validate_runtime_node(node) for node in nodes]
    seen_devs: set[str] = set()
    seen_tables: set[int] = set()
    seen_ports: set[int] = set()
    for vn in validated_nodes:
        dev = str(vn["dev"])
        table = parse_int(vn["table"])
        port = parse_int(vn["listen_port"])
        if dev in seen_devs or table in seen_tables or port in seen_ports:
            raise ValueError(f"duplicate egress resource allocation: dev={dev} table={table} port={port}")
        seen_devs.add(dev)
        seen_tables.add(table)
        seen_ports.add(port)
    tunnels = [Tunnel(vn) for vn in validated_nodes]

    def handle_signal(signum: int, frame: Any) -> None:
        stop_event.set()

    signal.signal(signal.SIGTERM, handle_signal)
    signal.signal(signal.SIGINT, handle_signal)
    if hasattr(signal, "SIGHUP"):
        signal.signal(signal.SIGHUP, handle_signal)

    last_replace_attempt = time.monotonic()
    try:
        while not stop_event.is_set():
            failed: list[Tunnel] = []
            start_targets = [
                tunnel
                for tunnel in tunnels
                if (not tunnel.is_running() or not tunnel.proxy_running()) and not tunnel.in_backoff()
            ]
            if start_targets:
                with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, min(HEALTH_CHECK_WORKERS, len(start_targets)))) as executor:
                    future_map = {executor.submit(tunnel.start): tunnel for tunnel in start_targets}
                    for future in concurrent.futures.as_completed(future_map):
                        tunnel = future_map[future]
                        try:
                            if not future.result() and tunnel.start_failures >= START_FAILURE_REPLACE_THRESHOLD:
                                failed.append(tunnel)
                        except Exception as exc:
                            log(f"{tunnel.node.get('name')} start error: {exc}")
                            tunnel.stop()
                            tunnel.mark_start_failed()
                            if tunnel.start_failures >= START_FAILURE_REPLACE_THRESHOLD:
                                failed.append(tunnel)

            if stop_event.is_set():
                break

            now = time.monotonic()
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

            if unhealthy and not stop_event.is_set():
                with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, min(HEALTH_CHECK_WORKERS, len(unhealthy)))) as executor:
                    future_map = {executor.submit(tunnel.restart): tunnel for tunnel in unhealthy}
                    for future in concurrent.futures.as_completed(future_map):
                        tunnel = future_map[future]
                        try:
                            if not future.result():
                                failed.append(tunnel)
                        except Exception as exc:
                            log(f"{tunnel.node.get('name')} restart error: {exc}")
                            tunnel.stop()
                            tunnel.mark_start_failed()
                            failed.append(tunnel)

            if failed and not stop_event.is_set() and time.monotonic() - last_replace_attempt >= 60.0:
                last_replace_attempt = time.monotonic()
                unique_failed = list(dict.fromkeys(failed))
                try:
                    replace_dead_tunnels(unique_failed, tunnels)
                except Exception as exc:
                    log(f"egress replacement error: {exc}")

            stop_event.wait(timeout=10.0)
    finally:
        with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, min(8, len(tunnels)))) as executor:
            futures = [executor.submit(tunnel.stop) for tunnel in tunnels]
            for future in futures:
                try:
                    future.result()
                except Exception as exc:
                    log(f"tunnel stop error: {exc}")
    return 0


def run_daemon(args: argparse.Namespace) -> int:
    ensure_private_dir(DATA_DIR)
    ensure_private_dir(CONFIG_DIR)
    with file_lock(DAEMON_LOCK_FILE, blocking=False):
        return _run_daemon_locked(args)


def yaml_quote(value: Any) -> str:
    encoded = json.dumps(str(value), ensure_ascii=False)
    return (
        encoded.replace("\u0085", "\\u0085")
        .replace("\u2028", "\\u2028")
        .replace("\u2029", "\\u2029")
    )


def format_uri_host(server: str) -> str:
    raw = str(server or "").strip()
    if raw.startswith("[") and raw.endswith("]"):
        raw = raw[1:-1]
    if not raw or any(ch.isspace() or ch in "@/?#" or ord(ch) < 32 for ch in raw):
        raise ValueError(f"invalid URI server host: {server!r}")
    try:
        addr = ipaddress.ip_address(raw)
    except ValueError:
        return raw
    return f"[{addr.compressed}]" if addr.version == 6 else addr.compressed


def tag_for_node(node: dict[str, Any]) -> str:
    tag = str(node.get("tag") or "")
    if not tag:
        raise ValueError("node missing persisted tag")
    return tag


def front_user_for_node(node: dict[str, Any]) -> str:
    user = str(node.get("front_user") or node.get("name") or "")
    if not user:
        raise ValueError("node missing persisted front_user")
    return user


def front_password_for_node(node: dict[str, Any]) -> str:
    password = str(node.get("front_password") or node.get("front_uuid") or "")
    if not password:
        raise ValueError("node missing persisted front_password")
    return password


def ss2022_key_bytes(method: str) -> int:
    if method not in ALLOWED_SS2022_MULTIUSER_CIPHERS:
        raise ValueError(
            f"multi-user Shadowsocks-2022 only supports {', '.join(sorted(ALLOWED_SS2022_MULTIUSER_CIPHERS))}; got {method!r}"
        )
    return 16 if method == "2022-blake3-aes-128-gcm" else 32


def ss2022_user_key_for_node(node: dict[str, Any], method: str) -> str:
    seed = f"{front_password_for_node(node)}:{node.get('front_uuid', '')}".encode()
    key = hashlib.sha256(seed).digest()[: ss2022_key_bytes(method)]
    return base64.b64encode(key).decode()


def _effective_ss2022_server_password(args: argparse.Namespace) -> str:
    return str(getattr(args, "ss2022_server_password", "") or os.environ.get("EGRESS_POOL_SS2022_SERVER_PASSWORD", "") or "")


def _effective_hy2_obfs_password(args: argparse.Namespace) -> str:
    return str(getattr(args, "hy2_obfs_password", "") or os.environ.get("EGRESS_POOL_HY2_OBFS_PASSWORD", "") or "")


def ss2022_client_password_for_node(node: dict[str, Any], args: argparse.Namespace) -> str:
    user_key = ss2022_user_key_for_node(node, args.ss2022_cipher)
    server_key = _effective_ss2022_server_password(args)
    if not server_key:
        raise ValueError("Shadowsocks-2022 multi-user client export requires --ss2022-server-password")
    return f"{server_key}:{user_key}"


def ss2022_uri_userinfo(method: str, password: str) -> str:
    raw = f"{method}:{password}".encode()
    return base64.urlsafe_b64encode(raw).decode().rstrip("=")


def eligible_nodes(state: Any, protocol: str) -> list[dict[str, Any]]:
    nodes_raw = state.get("nodes", []) if isinstance(state, dict) else []
    if not isinstance(nodes_raw, list):
        return []
    result: list[dict[str, Any]] = []
    seen_users: set[str] = set(RESERVED_PRIMARY_USERS)
    seen_tags: set[str] = set()
    for node in nodes_raw:
        if not isinstance(node, dict):
            continue
        name = str(node.get("name") or "")
        tag = str(node.get("tag") or "")
        user = str(node.get("front_user") or name)
        port = parse_int(node.get("listen_port"), 0)
        if not name or not tag or not user or not 1024 <= port <= 65535:
            continue
        if user in seen_users or tag in seen_tags:
            continue
        if protocol in {"vless", "argo"} and not node.get("front_uuid"):
            continue
        if protocol in {"hy2", "anytls", "ss2022"} and not (node.get("front_password") or node.get("front_uuid")):
            continue
        seen_users.add(user)
        seen_tags.add(tag)
        result.append(node)
    return result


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
    ensure_private_dir(DATA_DIR)
    ensure_private_dir(CONFIG_DIR)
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
    protocol = state_front_protocol(state)
    for node in eligible_nodes(state, protocol):
        print(node.get("name", ""))
    return 0


def emit_clash(args: argparse.Namespace) -> int:
    state = read_json(STATE_FILE, {})
    protocol = state_front_protocol(state)
    port = parse_int(args.port)
    if not 1 <= port <= 65535:
        raise ValueError("invalid --port")
    hy2_obfs_password = _effective_hy2_obfs_password(args)
    for node in eligible_nodes(state, protocol):
        print(f"  - name: {yaml_quote(node.get('name'))}")
        if protocol == "vless":
            print("    type: vless")
            print(f"    server: {yaml_quote(args.server)}")
            print(f"    port: {port}")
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
            print(f"    port: {port}")
            print(f"    password: {yaml_quote(front_password_for_node(node))}")
            print('    up: "100 Mbps"')
            print('    down: "1000 Mbps"')
            print(f"    sni: {yaml_quote(args.sni or args.server)}")
            print("    skip-cert-verify: false")
            print("    udp: false")
            print("    ip-version: ipv4-prefer")
            print("    alpn:")
            print("      - h3")
            if args.hy2_obfs_enabled == "1" and hy2_obfs_password:
                print("    obfs: salamander")
                print(f"    obfs-password: {yaml_quote(hy2_obfs_password)}")
        elif protocol == "anytls":
            print("    type: anytls")
            print(f"    server: {yaml_quote(args.server)}")
            print(f"    port: {port}")
            print(f"    password: {yaml_quote(front_password_for_node(node))}")
            print("    client-fingerprint: chrome")
            print("    udp: false")
            print("    ip-version: ipv4-prefer")
            print(f"    sni: {yaml_quote(args.sni or args.server)}")
            print("    alpn:")
            print("      - h2")
            print("      - http/1.1")
            print("    skip-cert-verify: false")
        elif protocol == "ss2022":
            print("    type: ss")
            print(f"    server: {yaml_quote(args.server)}")
            print(f"    port: {port}")
            print(f"    cipher: {yaml_quote(args.ss2022_cipher)}")
            print(f"    password: {yaml_quote(ss2022_client_password_for_node(node, args))}")
            print("    udp: false")
            print("    ip-version: ipv4-prefer")
        elif protocol == "argo":
            print("    type: vless")
            print(f"    server: {yaml_quote(args.server)}")
            print(f"    port: {port}")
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
    server_host = format_uri_host(args.server)
    port = parse_int(args.port)
    if not 1 <= port <= 65535:
        raise ValueError("invalid --port")
    hy2_obfs_password = _effective_hy2_obfs_password(args)
    for node in eligible_nodes(state, protocol):
        label = urllib.parse.quote(str(node.get("name", PUBLIC_FEATURE_LABEL)), safe="")
        if protocol == "vless":
            params = {
                "encryption": "none",
                "security": "reality",
                "sni": args.sni or args.server,
                "fp": "chrome",
                "pbk": args.public_key,
                "sid": args.short_id,
                "spx": "/",
                "type": "tcp",
            }
            query = urllib.parse.urlencode(params, quote_via=urllib.parse.quote)
            uid = urllib.parse.quote(str(node.get("front_uuid")), safe="")
            print(f"vless://{uid}@{server_host}:{port}?{query}#{label}")
        elif protocol == "hy2":
            params = {
                "sni": args.sni or args.server,
                "insecure": "0",
                "alpn": "h3",
            }
            if args.hy2_obfs_enabled == "1" and hy2_obfs_password:
                params["obfs"] = "salamander"
                params["obfs-password"] = hy2_obfs_password
            query = urllib.parse.urlencode(params, quote_via=urllib.parse.quote)
            password = urllib.parse.quote(front_password_for_node(node), safe="")
            print(f"hysteria2://{password}@{server_host}:{port}?{query}#{label}")
        elif protocol == "anytls":
            params = {
                "sni": args.sni or args.server,
                "insecure": "0",
            }
            query = urllib.parse.urlencode(params, quote_via=urllib.parse.quote)
            password = urllib.parse.quote(front_password_for_node(node), safe="")
            print(f"anytls://{password}@{server_host}:{port}/?{query}#{label}")
        elif protocol == "ss2022":
            password = ss2022_client_password_for_node(node, args)
            userinfo = ss2022_uri_userinfo(args.ss2022_cipher, password)
            print(f"ss://{userinfo}@{server_host}:{port}#{label}")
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
            query = urllib.parse.urlencode(params, quote_via=urllib.parse.quote)
            uid = urllib.parse.quote(str(node.get("front_uuid")), safe="")
            print(f"vless://{uid}@{server_host}:{port}?{query}#{label}")
    return 0


def emit_singbox_users(args: argparse.Namespace) -> int:
    state = read_json(STATE_FILE, {})
    protocol = state_front_protocol(state)
    users = []
    for node in eligible_nodes(state, protocol):
        if protocol in {"vless", "argo"}:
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
    protocol = state_front_protocol(state)
    nodes = eligible_nodes(state, protocol)
    proxy_user = str(cfg.get("proxy_user") or "") if isinstance(cfg, dict) else ""
    proxy_pass = str(cfg.get("proxy_pass") or "") if isinstance(cfg, dict) else ""
    if nodes and (not proxy_user or not proxy_pass):
        raise RuntimeError("egress state missing proxy_user/proxy_pass")
    outbounds = []
    for node in nodes:
        outbounds.append(
            {
                "type": "socks",
                "tag": tag_for_node(node),
                "server": "127.0.0.1",
                "server_port": parse_int(node.get("listen_port")),
                "version": "5",
                "network": "tcp",
                "username": proxy_user,
                "password": proxy_pass,
            }
        )
    print(json.dumps(outbounds, ensure_ascii=False))
    return 0


def emit_singbox_rules(_: argparse.Namespace) -> int:
    state = read_json(STATE_FILE, {})
    protocol = state_front_protocol(state)
    rules = []
    for node in eligible_nodes(state, protocol):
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
    nodes_raw = state.get("nodes", []) if isinstance(state, dict) else []
    nodes = [n for n in nodes_raw if isinstance(n, dict)] if isinstance(nodes_raw, list) else []
    print(f"{PUBLIC_FEATURE_LABEL} front protocol: {protocol}")
    print(f"{PUBLIC_FEATURE_LABEL} nodes: {len(nodes)}")
    for node in nodes:
        speed = round(parse_int(node.get("speed_bps")) / 1000000, 2)
        name = str(node.get("name") or "")
        print(
            f"{name:<18} port={node.get('listen_port')} "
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
    p_clash.add_argument("--ss2022-cipher", default="2022-blake3-aes-128-gcm")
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
    p_uri.add_argument("--ss2022-cipher", default="2022-blake3-aes-128-gcm")
    p_uri.add_argument("--ss2022-server-password", default="")
    p_uri.set_defaults(func=emit_uri)
    p_users = sub.add_parser("emit-singbox-users")
    p_users.add_argument("--ss2022-cipher", default="2022-blake3-aes-128-gcm")
    p_users.set_defaults(func=emit_singbox_users)
    sub.add_parser("emit-singbox-outbounds").set_defaults(func=emit_singbox_outbounds)
    sub.add_parser("emit-singbox-rules").set_defaults(func=emit_singbox_rules)
    sub.add_parser("status").set_defaults(func=status)
    args = parser.parse_args()
    try:
        return int(args.func(args) or 0)
    except (ValueError, RuntimeError) as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except KeyboardInterrupt:
        raise SystemExit(130)
