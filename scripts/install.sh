#!/bin/bash
set -Eeuo pipefail

# ---------------------------------------------------------------------------
# Service manager adaptation layer
#
# Every service lifecycle call in this installer goes through svc_*. The
# systemd branch preserves the previous behaviour byte for byte; the OpenRC and
# SysV branches are the seam that lets the same code drive Alpine and other
# non-systemd hosts. Unit-file paths go through svc_unit_dir/svc_unit_path so a
# later change can emit native OpenRC init scripts without touching callers.
# ---------------------------------------------------------------------------

INIT_SYSTEM=""

detect_init_system() {
  if [[ -n "$INIT_SYSTEM" ]]; then
    printf '%s\n' "$INIT_SYSTEM"
    return 0
  fi

  if [[ -d /run/systemd/system ]] && command -v systemctl >/dev/null 2>&1; then
    INIT_SYSTEM="systemd"
  elif command -v rc-service >/dev/null 2>&1; then
    INIT_SYSTEM="openrc"
  elif command -v systemctl >/dev/null 2>&1; then
    INIT_SYSTEM="systemd"
  elif command -v service >/dev/null 2>&1 && [[ -d /etc/init.d ]]; then
    INIT_SYSTEM="sysvinit"
  else
    INIT_SYSTEM="unknown"
  fi

  printf '%s\n' "$INIT_SYSTEM"
}

init_system_is_systemd() { [[ "$(detect_init_system)" == "systemd" ]]; }

# OpenRC service names carry no unit suffix; systemd needs the suffix kept.
svc_unit_name() {
  local name="$1"
  case "$(detect_init_system)" in
    systemd) printf '%s' "$name" ;;
    *) printf '%s' "${name%.service}" | sed -E 's/[.](service|timer|path|socket|target)$//' ;;
  esac
}

svc_unit_dir() {
  case "$(detect_init_system)" in
    openrc|sysvinit) printf '%s' "/etc/init.d" ;;
    *) printf '%s' "/etc/systemd/system" ;;
  esac
}

svc_unit_path() {
  printf '%s/%s' "$(svc_unit_dir)" "$(svc_unit_name "$1")"
}

svc_supports_units() {
  case "$(detect_init_system)" in
    systemd) return 0 ;;
    *) return 1 ;;
  esac
}

# Native unit writers in this installer still emit systemd units. Refuse to
# write them on a host whose init system cannot read them, instead of dropping
# a systemd file into /etc/init.d. Native OpenRC/SysV emitters land in a later
# change; until then non-systemd hosts must use the Alpine sidecar installer.
svc_require_units() {
  if svc_supports_units; then
    return 0
  fi
  red "当前系统使用 $(detect_init_system)，本脚本当前仅支持在 systemd 系统上生成服务单元。"
  return 1
}

# Absolute path to systemctl for unit files that must invoke it directly
# (ExecStartPost cannot rely on PATH lookup). Resolved once at load time.
SYSTEMCTL_BIN="$(command -v systemctl 2>/dev/null || printf '%s' /usr/bin/systemctl)"

svc_supports_credentials() {
  local version
  [[ "$(detect_init_system)" == "systemd" ]] || return 1
  version="$(systemctl --version 2>/dev/null | awk 'NR == 1 { print $2; exit }')"
  version="${version%%[^0-9]*}"
  [[ "$version" =~ ^[0-9]+$ && "$version" -ge 247 ]]
}

svc_start() {
  local name
  case "$(detect_init_system)" in
    systemd) systemctl start "$@" ;;
    openrc)
      for name in "$@"; do rc-service "$(svc_unit_name "$name")" start || return 1; done
      ;;
    sysvinit)
      for name in "$@"; do service "$(svc_unit_name "$name")" start || return 1; done
      ;;
    *) return 1 ;;
  esac
}

svc_stop() {
  local name
  case "$(detect_init_system)" in
    systemd) systemctl stop "$@" ;;
    openrc)
      for name in "$@"; do rc-service "$(svc_unit_name "$name")" stop || return 1; done
      ;;
    sysvinit)
      for name in "$@"; do service "$(svc_unit_name "$name")" stop || return 1; done
      ;;
    *) return 1 ;;
  esac
}

svc_restart() {
  local name
  case "$(detect_init_system)" in
    systemd) systemctl restart "$@" ;;
    openrc)
      for name in "$@"; do rc-service "$(svc_unit_name "$name")" restart || return 1; done
      ;;
    sysvinit)
      for name in "$@"; do service "$(svc_unit_name "$name")" restart || return 1; done
      ;;
    *) return 1 ;;
  esac
}

svc_try_restart() {
  local name
  case "$(detect_init_system)" in
    systemd) systemctl try-restart "$@" ;;
    openrc)
      for name in "$@"; do
        svc_is_active "$name" || continue
        rc-service "$(svc_unit_name "$name")" restart || true
      done
      ;;
    *) return 0 ;;
  esac
}

svc_try_reload_or_restart() {
  local name
  case "$(detect_init_system)" in
    systemd) systemctl try-reload-or-restart "$@" ;;
    openrc)
      for name in "$@"; do
        svc_is_active "$name" || continue
        rc-service "$(svc_unit_name "$name")" reload 2>/dev/null ||
          rc-service "$(svc_unit_name "$name")" restart || true
      done
      ;;
    *) return 0 ;;
  esac
}

svc_enable() {
  local name
  case "$(detect_init_system)" in
    systemd) systemctl enable "$@" ;;
    openrc)
      for name in "$@"; do rc-update add "$(svc_unit_name "$name")" default || return 1; done
      ;;
    sysvinit)
      command -v update-rc.d >/dev/null 2>&1 || return 0
      for name in "$@"; do update-rc.d "$(svc_unit_name "$name")" defaults >/dev/null 2>&1 || return 1; done
      ;;
    *) return 1 ;;
  esac
}

svc_disable() {
  local name
  case "$(detect_init_system)" in
    systemd) systemctl disable "$@" ;;
    openrc)
      for name in "$@"; do rc-update del "$(svc_unit_name "$name")" default >/dev/null 2>&1 || true; done
      ;;
    sysvinit)
      command -v update-rc.d >/dev/null 2>&1 || return 0
      for name in "$@"; do update-rc.d -f "$(svc_unit_name "$name")" remove >/dev/null 2>&1 || true; done
      ;;
    *) return 1 ;;
  esac
}

svc_enable_now() {
  local name rc=0
  case "$(detect_init_system)" in
    systemd) systemctl enable --now "$@" ;;
    *)
      for name in "$@"; do
        svc_enable "$name" || rc=1
        svc_start "$name" || rc=1
      done
      return "$rc"
      ;;
  esac
}

svc_disable_now() {
  local name rc=0
  case "$(detect_init_system)" in
    systemd) systemctl disable --now "$@" ;;
    *)
      for name in "$@"; do
        svc_stop "$name" >/dev/null 2>&1 || true
        svc_disable "$name" || rc=1
      done
      return "$rc"
      ;;
  esac
}

svc_is_active() {
  local name
  case "$(detect_init_system)" in
    systemd) systemctl is-active --quiet "$@" ;;
    openrc)
      for name in "$@"; do
        rc-service "$(svc_unit_name "$name")" status >/dev/null 2>&1 || return 1
      done
      ;;
    sysvinit)
      for name in "$@"; do
        service "$(svc_unit_name "$name")" status >/dev/null 2>&1 || return 1
      done
      ;;
    *) return 1 ;;
  esac
}

# Human-readable state for status output ("active", "inactive", "unknown").
svc_active_state() {
  local name="${1:-}"
  [[ -n "$name" ]] || { printf '%s' "unknown"; return 0; }

  case "$(detect_init_system)" in
    systemd)
      systemctl is-active "$name" 2>/dev/null || true
      ;;
    openrc|sysvinit)
      if svc_is_active "$name"; then printf '%s' "active"; else printf '%s' "inactive"; fi
      ;;
    *) printf '%s' "unknown" ;;
  esac
}

# SysV start links are named S<NN><unit> in /etc/rc<level>.d. `[[ -e glob ]]`
# does not expand, so probe the two common widths explicitly.
sysvinit_has_start_link() {
  local dir="$1" unit="$2" link
  [[ -n "$unit" ]] || return 1
  for link in "$dir"/S??"$unit" "$dir"/S???"$unit"; do
    [[ -e "$link" ]] && return 0
  done
  return 1
}

svc_is_enabled() {
  local name
  case "$(detect_init_system)" in
    systemd) systemctl is-enabled --quiet "$@" ;;
    openrc)
      for name in "$@"; do
        rc-update show 2>/dev/null | awk '{print $1}' | grep -qx "$(svc_unit_name "$name")" || return 1
      done
      ;;
    sysvinit)
      for name in "$@"; do
        sysvinit_has_start_link /etc/rc2.d "$(svc_unit_name "$name")" || return 1
      done
      ;;
    *) return 1 ;;
  esac
}

svc_is_masked() {
  local name="${1:-}"
  case "$(detect_init_system)" in
    systemd) [[ "$(systemctl is-enabled "$name" 2>/dev/null || true)" == "masked" ]] ;;
    *) return 1 ;;
  esac
}

svc_mask() {
  case "$(detect_init_system)" in
    systemd) systemctl mask "$@" ;;
    *) return 0 ;;
  esac
}

svc_unmask() {
  case "$(detect_init_system)" in
    systemd) systemctl unmask "$@" ;;
    *) return 0 ;;
  esac
}

svc_daemon_reload() {
  case "$(detect_init_system)" in
    systemd) systemctl daemon-reload ;;
    *) return 0 ;;
  esac
}

svc_status() {
  local name
  case "$(detect_init_system)" in
    systemd) SYSTEMD_COLORS=1 systemctl status "$@" ;;
    openrc)
      name="$(svc_unit_name "$1")"
      rc-service "$name" status
      ;;
    sysvinit)
      name="$(svc_unit_name "$1")"
      service "$name" status
      ;;
    *) return 1 ;;
  esac
}

svc_show_property() {
  local property="$1" name="$2"
  case "$(detect_init_system)" in
    systemd) systemctl show -p "$property" --value "$name" 2>/dev/null || true ;;
    *) printf '%s' "n/a" ;;
  esac
}

svc_list_unit_files() {
  case "$(detect_init_system)" in
    systemd) systemctl list-unit-files --no-legend --no-pager 2>/dev/null | awk '{print $1}' ;;
    openrc|sysvinit) ls -1 /etc/init.d 2>/dev/null || true ;;
    *) return 0 ;;
  esac
}

svc_reboot() {
  case "$(detect_init_system)" in
    systemd) systemctl reboot || reboot ;;
    *) reboot ;;
  esac
}

# Mirrors `svc_logs -u NAME ...`. Non-systemd hosts read the conventional
# /var/log/<name>.log files instead of the journal.
svc_logs() {
  local name="" lines="50"
  local -a names=()

  if init_system_is_systemd; then
    journalctl "$@"
    return $?
  fi

  # Non-systemd: only "-u NAME" pairs are meaningful; "-n N" sets the tail
  # length and every other flag is ignored.
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -u)
        shift
        [[ -n "${1:-}" ]] && names+=("$(svc_unit_name "$1")")
        ;;
      -n)
        shift
        [[ -n "${1:-}" ]] && lines="$1"
        ;;
    esac
    shift || true
  done

  for name in "${names[@]:-}"; do
    [[ -n "$name" ]] || continue
    [[ -f "/var/log/${name}.log" ]] || continue
    printf '===== /var/log/%s.log =====\n' "$name"
    tail -n "$lines" "/var/log/${name}.log" || true
  done
}

# ---------------------------------------------------------------------------
# Package manager adaptation layer
#
# Every package operation in this installer goes through pkg_*. The apt branch
# preserves the previous behaviour byte for byte, including the dpkg frontend
# lock timeout. The dnf/yum/apk branches are the seam that lets the same code
# drive non-Debian hosts later.
#
# Package *names* are deliberately not translated here: call sites still pass
# Debian names, and a future port has to map them per distro.
# ---------------------------------------------------------------------------

PKG_MANAGER=""

detect_pkg_manager() {
  if [[ -n "$PKG_MANAGER" ]]; then
    printf '%s\n' "$PKG_MANAGER"
    return 0
  fi

  if command -v apt-get >/dev/null 2>&1; then
    PKG_MANAGER="apt"
  elif command -v dnf >/dev/null 2>&1; then
    PKG_MANAGER="dnf"
  elif command -v yum >/dev/null 2>&1; then
    PKG_MANAGER="yum"
  elif command -v apk >/dev/null 2>&1; then
    PKG_MANAGER="apk"
  else
    PKG_MANAGER="unknown"
  fi

  printf '%s\n' "$PKG_MANAGER"
}

pkg_manager_is_apt() { [[ "$(detect_pkg_manager)" == "apt" ]]; }

# The ID field of /etc/os-release, or an empty string when it is unreadable.
host_os_id() {
  [[ -r /etc/os-release ]] || return 0
  # shellcheck disable=SC1091
  . /etc/os-release
  printf '%s' "${ID:-}"
}

# apt needs a root-owned /tmp and a non-interactive frontend; the other
# managers have no equivalent prerequisite.
pkg_prepare_host() {
  ensure_standard_tmp_permissions
  if pkg_manager_is_apt; then
    export DEBIAN_FRONTEND=noninteractive
  fi
}

# Refresh repository metadata. apt keeps the resilient retry that temporarily
# disables sources without a Release file.
pkg_refresh() {
  case "$(detect_pkg_manager)" in
    apt) apt_get_update_resilient ;;
    dnf) dnf -y makecache ;;
    yum) yum -y makecache ;;
    apk) apk update ;;
    *) return 1 ;;
  esac
}

pkg_install() {
  [[ $# -gt 0 ]] || return 0

  case "$(detect_pkg_manager)" in
    apt) apt_get install -y "$@" ;;
    dnf) dnf install -y "$@" ;;
    yum) yum install -y "$@" ;;
    apk) apk add --no-cache "$@" ;;
    *) return 1 ;;
  esac
}

# True when the configured repositories can resolve the package.
pkg_has_package() {
  local package="${1:-}"
  [[ -n "$package" ]] || return 1

  case "$(detect_pkg_manager)" in
    apt) apt-cache show "$package" >/dev/null 2>&1 ;;
    dnf) dnf -q info "$package" >/dev/null 2>&1 ;;
    yum) yum -q info "$package" >/dev/null 2>&1 ;;
    apk) apk search -x "$package" >/dev/null 2>&1 ;;
    *) return 1 ;;
  esac
}

# Candidate version of a repository package, or an empty string when the
# package has no installable candidate.
pkg_candidate_version() {
  local package="${1:-}"
  [[ -n "$package" ]] || return 0

  case "$(detect_pkg_manager)" in
    apt)
      apt-cache policy "$package" 2>/dev/null |
        awk '/Candidate:/ { candidate = $2; exit } END { if (candidate != "(none)") print candidate }'
      ;;
    dnf) dnf -q list --available "$package" 2>/dev/null | awk 'NR == 2 { print $2 }' ;;
    yum) yum -q list available "$package" 2>/dev/null | awk 'NR == 2 { print $2 }' ;;
    apk) apk search -x "$package" 2>/dev/null | head -n 1 ;;
    *) return 0 ;;
  esac
}

# Ubuntu splits some packages into universe. Enabling a component is an apt
# concept, so this is a no-op everywhere else.
pkg_enable_universe() {
  pkg_manager_is_apt || return 1
  [[ "$(host_os_id)" == "ubuntu" ]] || return 1
  command -v add-apt-repository >/dev/null 2>&1 || return 1
  add-apt-repository -y universe
}

# APT wrapper that waits for the dpkg frontend lock instead of failing when
# Ubuntu's unattended-upgrades still holds it during the first boot.
apt_get() {
  [[ "$APT_LOCK_TIMEOUT_SECONDS" =~ ^[0-9]+$ ]] || {
    red "APT 锁等待时间无效：${APT_LOCK_TIMEOUT_SECONDS}"
    return 2
  }
  command apt-get -o "DPkg::Lock::Timeout=${APT_LOCK_TIMEOUT_SECONDS}" "$@"
}

# ---------------------------------------------------------------------------
# Service account adaptation layer
#
# Every system account and group operation goes through acct_*. The Debian
# branch keeps the previous useradd/groupadd flags byte for byte. Lookups fall
# back to parsing /etc/group and /etc/passwd when getent is unavailable, which
# is the case on minimal images that do not ship libc-bin's getent.
# ---------------------------------------------------------------------------

acct_group_exists() {
  local name="${1:-}"
  [[ -n "$name" ]] || return 1
  if command -v getent >/dev/null 2>&1; then
    getent group "$name" >/dev/null 2>&1
  else
    grep -q "^${name}:" /etc/group 2>/dev/null
  fi
}

acct_user_exists() {
  local name="${1:-}"
  [[ -n "$name" ]] || return 1
  if command -v getent >/dev/null 2>&1; then
    getent passwd "$name" >/dev/null 2>&1
  else
    grep -q "^${name}:" /etc/passwd 2>/dev/null
  fi
}

# Creates a system group unless it already exists. Returns 0 when the group is
# present afterwards, so callers can set their "we created it" marker from the
# return value.
acct_ensure_group() {
  local name="$1"
  acct_group_exists "$name" && return 1
  if command -v groupadd >/dev/null 2>&1; then
    groupadd --system "$name" || return 2
  elif command -v addgroup >/dev/null 2>&1; then
    addgroup -S "$name" || return 2
  else
    red "缺少 groupadd / addgroup，无法创建系统组 ${name}。"
    return 2
  fi
}

# First nologin shell that exists on this host. Debian and Ubuntu resolve to
# /usr/sbin/nologin, which is the value this installer used to hardcode.
acct_nologin_shell() {
  local candidate
  for candidate in /usr/sbin/nologin /sbin/nologin /bin/false /usr/bin/false; do
    if [[ -x "$candidate" ]]; then
      printf '%s' "$candidate"
      return 0
    fi
  done
  printf '%s' /bin/false
}

# Creates a system user without a login shell. Returns 1 when it already
# exists, 2 on a hard failure.
acct_ensure_user() {
  local name="$1" group="$2" home="${3:-/nonexistent}"
  acct_user_exists "$name" && return 1
  if command -v useradd >/dev/null 2>&1; then
    useradd --system --gid "$group" --no-create-home \
      --home-dir "$home" --shell "$(acct_nologin_shell)" "$name" || return 2
  elif command -v adduser >/dev/null 2>&1; then
    adduser -S -D -H -G "$group" -h "$home" -s "$(acct_nologin_shell)" "$name" || return 2
  else
    red "缺少 useradd / adduser，无法创建系统账户 ${name}。"
    return 2
  fi
}

# Call-site wrappers. They preserve the original `set -e` contract: creating a
# required service account is fatal when it fails, while "already exists" is a
# normal, non-fatal outcome the caller records in its *_CREATED marker.
acct_ensure_group_created() {
  local rc=0
  acct_ensure_group "$1" || rc=$?
  case "$rc" in
    0) return 0 ;;
    1) return 1 ;;
    *) red "无法创建系统组 $1，安装中止。"; exit 1 ;;
  esac
}

acct_ensure_user_created() {
  local rc=0
  acct_ensure_user "$1" "$2" "${3:-/nonexistent}" || rc=$?
  case "$rc" in
    0) return 0 ;;
    1) return 1 ;;
    *) red "无法创建系统账户 $1，安装中止。"; exit 1 ;;
  esac
}

acct_delete_user() {
  local name="${1:-}"
  [[ -n "$name" ]] || return 0
  acct_user_exists "$name" || return 0
  userdel "$name" >/dev/null 2>&1 || true
}

acct_delete_group() {
  local name="${1:-}"
  [[ -n "$name" ]] || return 0
  acct_group_exists "$name" || return 0
  groupdel "$name" >/dev/null 2>&1 || true
}

# True when a service account can read a path, without needing a login shell.
acct_can_read_as() {
  local user="$1" path="$2"
  command -v runuser >/dev/null 2>&1 || return 1
  runuser -u "$user" -- test -r "$path"
}



# ---------------------------------------------------------------------------
# sysctl adaptation layer
#
# Every kernel-parameter call goes through sysctl_*. Reading returns an empty
# string when the tool or the key is missing so callers keep their previous
# "unknown" fallbacks; the file loaders keep the strict/best-effort split that
# the BBR and L2TP paths relied on.
# ---------------------------------------------------------------------------

sysctl_available() { command -v sysctl >/dev/null 2>&1; }

# Read one key. Prints nothing when sysctl or the key is unavailable.
sysctl_read() {
  local key="${1:-}"
  [[ -n "$key" ]] || return 0
  sysctl_available || return 0
  sysctl -n "$key" 2>/dev/null || true
}

# Apply a single key at runtime ("net.ipv4.ip_forward=0").
sysctl_write() {
  local assignment="${1:-}"
  [[ -n "$assignment" ]] || return 1
  sysctl_available || return 1
  sysctl -w "$assignment" >/dev/null 2>&1
}

# Best-effort load of a sysctl.d file: "-e" ignores keys the kernel lacks.
sysctl_apply_file() {
  local file="${1:-}"
  [[ -n "$file" ]] || return 1
  sysctl_available || return 1
  sysctl -e -p "$file" >/dev/null 2>&1
}

# Strict load of a sysctl.d file. A non-zero result must abort the caller.
sysctl_load_file() {
  local file="${1:-}"
  [[ -n "$file" ]] || return 1
  sysctl_available || return 1
  sysctl -p "$file" >/dev/null 2>&1
}

# Reload every configured file, used after removing one of ours.
sysctl_apply_all() {
  sysctl_available || return 1
  sysctl --system >/dev/null 2>&1
}

# ---------------------------------------------------------------------------
# Firewall adaptation layer
#
# Every packet-filter and NAT operation goes through fw_*. The iptables backend
# preserves the previous behaviour, including the standalone HY2 port-hopping
# helpers that sing-box runs at ExecStartPre/ExecStopPost: those cannot source
# this installer, so fw_emit_udp_redirect_helper owns their syntax too and is
# the single place that spells out the rule text. The nftables backend covers
# the filter-table subset and refuses NAT redirection with a clear message
# instead of silently doing nothing. Alpine uses its own sidecar installer
# (menu 17) and never reaches this layer.
# ---------------------------------------------------------------------------

FW_BACKEND=""
FW_IPTABLES_WAIT_SECONDS="${VXR_FW_LOCK_WAIT_SECONDS:-5}"
[[ "$FW_IPTABLES_WAIT_SECONDS" =~ ^[0-9]+$ ]] || FW_IPTABLES_WAIT_SECONDS=5

fw_detect_backend() {
  if [[ -n "$FW_BACKEND" ]]; then
    printf '%s\n' "$FW_BACKEND"
    return 0
  fi

  if command -v iptables >/dev/null 2>&1; then
    FW_BACKEND="iptables"
  elif command -v nft >/dev/null 2>&1; then
    FW_BACKEND="nftables"
  else
    FW_BACKEND="none"
  fi

  printf '%s\n' "$FW_BACKEND"
}

fw_backend_is_iptables() { [[ "$(fw_detect_backend)" == "iptables" ]]; }

# The two dispatchers below are the only place that names the binaries. "-w"
# serialises concurrent writers (iptables >= 1.4.20); the L2TP path already
# used it and the other call sites now share the same lock wait.
fw_iptables() {
  iptables -w "$FW_IPTABLES_WAIT_SECONDS" "$@"
}

fw_ip6tables() {
  ip6tables -w "$FW_IPTABLES_WAIT_SECONDS" "$@"
}

fw_available() { [[ "$(fw_detect_backend)" != "none" ]]; }

# v6 rules only when the binary exists *and* the nat table is usable.
fw_ipv6_available() {
  fw_backend_is_iptables || return 1
  command -v ip6tables >/dev/null 2>&1 || return 1
  fw_ip6tables -t nat -L PREROUTING >/dev/null 2>&1
}

# Weaker probe used while deleting rules: match what the emitted del helper
# did, which only checked for the binary.
fw_ipv6_usable() {
  fw_backend_is_iptables || return 1
  command -v ip6tables >/dev/null 2>&1
}

fw_require() {
  case "$(fw_detect_backend)" in
    iptables) return 0 ;;
    nftables)
      red "当前主机仅检测到 nft，缺少 iptables（或 iptables-nft 兼容层），无法应用转发与 NAT 规则。"
      red "请安装 iptables 包（Debian/Ubuntu: apt-get install -y iptables）后重试。"
      return 1
      ;;
    *)
      red "缺少 iptables，无法应用转发与 NAT 规则。"
      return 1
      ;;
  esac
}

fw_rule_exists() {
  local table="$1" chain="$2"
  shift 2
  fw_backend_is_iptables || return 1
  fw_iptables -t "$table" -C "$chain" "$@" >/dev/null 2>&1
}

fw_rule_insert() {
  local table="$1" chain="$2"
  shift 2
  if ! fw_rule_exists "$table" "$chain" "$@"; then
    fw_iptables -t "$table" -I "$chain" 1 "$@"
  fi
}

fw_rule_append() {
  local table="$1" chain="$2"
  shift 2
  fw_iptables -t "$table" -A "$chain" "$@"
}

fw_rule_delete() {
  local table="$1" chain="$2"
  shift 2
  fw_iptables -t "$table" -D "$chain" "$@"
}

# Remove every copy of a rule, tolerating the duplicates left behind by older
# append-only releases.
fw_rule_delete_all() {
  local table="$1" chain="$2"
  shift 2
  while fw_rule_exists "$table" "$chain" "$@"; do
    fw_rule_delete "$table" "$chain" "$@" || return 1
  done
}

# Accept an inbound TCP port in the filter table. Inserting at the head keeps
# the rule effective on images whose INPUT chain already rejects first.
fw_allow_input_tcp() {
  local port="${1:-}"
  [[ -n "$port" ]] || return 1
  fw_rule_insert filter INPUT -p tcp --dport "$port" -j ACCEPT
}

fw_deny_input_tcp() {
  local port="${1:-}"
  [[ -n "$port" ]] || return 1
  fw_rule_delete_all filter INPUT -p tcp --dport "$port" -j ACCEPT
}

# UDP range -> single port REDIRECT used by the Hysteria2 port-hopping setup.
fw_redirect_udp_range() {
  local range="${1:-}" to_port="${2:-}" comment="${3:-}" iptables_range
  [[ -n "$range" && -n "$to_port" ]] || return 1
  fw_backend_is_iptables || {
    red "UDP 端口跳跃依赖 iptables；nftables 后端未实现该 REDIRECT。"
    return 1
  }
  iptables_range="${range/-/:}"

  while fw_iptables -t nat -D PREROUTING -p udp -m addrtype --dst-type LOCAL --dport "$iptables_range" -m comment --comment "$comment" -j REDIRECT --to-ports "$to_port" >/dev/null 2>&1; do :; done
  while fw_iptables -t nat -D PREROUTING -p udp --dport "$iptables_range" -m comment --comment "$comment" -j REDIRECT --to-ports "$to_port" >/dev/null 2>&1; do :; done
  fw_iptables -t nat -A PREROUTING -p udp -m addrtype --dst-type LOCAL --dport "$iptables_range" -m comment --comment "$comment" -j REDIRECT --to-ports "$to_port"

  if fw_ipv6_available; then
    while fw_ip6tables -t nat -D PREROUTING -p udp -m addrtype --dst-type LOCAL --dport "$iptables_range" -m comment --comment "$comment" -j REDIRECT --to-ports "$to_port" >/dev/null 2>&1; do :; done
    while fw_ip6tables -t nat -D PREROUTING -p udp --dport "$iptables_range" -m comment --comment "$comment" -j REDIRECT --to-ports "$to_port" >/dev/null 2>&1; do :; done
    fw_ip6tables -t nat -A PREROUTING -p udp -m addrtype --dst-type LOCAL --dport "$iptables_range" -m comment --comment "$comment" -j REDIRECT --to-ports "$to_port" || true
  fi
}

fw_unredirect_udp_range() {
  local range="${1:-}" to_port="${2:-}" comment="${3:-}" iptables_range
  [[ -n "$range" && -n "$to_port" ]] || return 1
  fw_backend_is_iptables || return 1
  iptables_range="${range/-/:}"

  while fw_iptables -t nat -D PREROUTING -p udp -m addrtype --dst-type LOCAL --dport "$iptables_range" -m comment --comment "$comment" -j REDIRECT --to-ports "$to_port" >/dev/null 2>&1; do :; done
  while fw_iptables -t nat -D PREROUTING -p udp --dport "$iptables_range" -m comment --comment "$comment" -j REDIRECT --to-ports "$to_port" >/dev/null 2>&1; do :; done

  if fw_ipv6_usable; then
    while fw_ip6tables -t nat -D PREROUTING -p udp -m addrtype --dst-type LOCAL --dport "$iptables_range" -m comment --comment "$comment" -j REDIRECT --to-ports "$to_port" >/dev/null 2>&1; do :; done
    while fw_ip6tables -t nat -D PREROUTING -p udp --dport "$iptables_range" -m comment --comment "$comment" -j REDIRECT --to-ports "$to_port" >/dev/null 2>&1; do :; done
  fi
}

# Print the standalone helper that sing-box runs for Hysteria2 port hopping.
# "add" installs the REDIRECT rules, anything else removes them. The script
# must stay self-contained, so the rule text is emitted literally.
fw_emit_udp_redirect_helper() {
  local mode="${1:-add}" range="${2:-}" to_port="${3:-}" comment="${4:-}"
  local iptables_range start_port end_port wait_sec ipt_bin ip6t_bin
  local q_range q_comment q_port q_ipt q_ip6t

  [[ "$range" =~ ^([0-9]{1,5})-([0-9]{1,5})$ ]] || return 1
  start_port="${BASH_REMATCH[1]}"
  end_port="${BASH_REMATCH[2]}"
  (( 10#$start_port >= 1 && 10#$end_port <= 65535 && 10#$start_port <= 10#$end_port )) || return 1
  [[ "$to_port" =~ ^[0-9]{1,5}$ ]] && (( 10#$to_port >= 1 && 10#$to_port <= 65535 )) || return 1
  [[ "$comment" =~ ^[A-Za-z0-9._-]{1,64}$ ]] || return 1
  wait_sec="${FW_IPTABLES_WAIT_SECONDS:-5}"
  [[ "$wait_sec" =~ ^[0-9]+$ ]] || wait_sec=5

  iptables_range="$((10#$start_port)):$((10#$end_port))"
  ipt_bin="$(command -v iptables 2>/dev/null || printf '%s' /usr/sbin/iptables)"
  ip6t_bin="$(command -v ip6tables 2>/dev/null || printf '%s' /usr/sbin/ip6tables)"
  printf -v q_range '%q' "$iptables_range"
  printf -v q_comment '%q' "$comment"
  printf -v q_port '%q' "$((10#$to_port))"
  printf -v q_ipt '%q' "$ipt_bin"
  printf -v q_ip6t '%q' "$ip6t_bin"

  if [[ "$mode" != "add" ]]; then
    cat <<EOF
#!${BASH_BIN:-/bin/bash}
set -euo pipefail
IPT=${q_ipt}
IP6T=${q_ip6t}
while "\$IPT" -w ${wait_sec} -t nat -D PREROUTING -p udp -m addrtype --dst-type LOCAL --dport ${q_range} -m comment --comment ${q_comment} -j REDIRECT --to-ports ${q_port} >/dev/null 2>&1; do :; done
while "\$IPT" -w ${wait_sec} -t nat -D PREROUTING -p udp --dport ${q_range} -m comment --comment ${q_comment} -j REDIRECT --to-ports ${q_port} >/dev/null 2>&1; do :; done
if [[ -x "\$IP6T" ]]; then
  while "\$IP6T" -w ${wait_sec} -t nat -D PREROUTING -p udp -m addrtype --dst-type LOCAL --dport ${q_range} -m comment --comment ${q_comment} -j REDIRECT --to-ports ${q_port} >/dev/null 2>&1; do :; done
  while "\$IP6T" -w ${wait_sec} -t nat -D PREROUTING -p udp --dport ${q_range} -m comment --comment ${q_comment} -j REDIRECT --to-ports ${q_port} >/dev/null 2>&1; do :; done
fi
EOF
    return 0
  fi

  cat <<EOF
#!${BASH_BIN:-/bin/bash}
set -euo pipefail
IPT=${q_ipt}
IP6T=${q_ip6t}
while "\$IPT" -w ${wait_sec} -t nat -D PREROUTING -p udp -m addrtype --dst-type LOCAL --dport ${q_range} -m comment --comment ${q_comment} -j REDIRECT --to-ports ${q_port} >/dev/null 2>&1; do :; done
while "\$IPT" -w ${wait_sec} -t nat -D PREROUTING -p udp --dport ${q_range} -m comment --comment ${q_comment} -j REDIRECT --to-ports ${q_port} >/dev/null 2>&1; do :; done
"\$IPT" -w ${wait_sec} -t nat -A PREROUTING -p udp -m addrtype --dst-type LOCAL --dport ${q_range} -m comment --comment ${q_comment} -j REDIRECT --to-ports ${q_port}
if [[ -x "\$IP6T" ]] && "\$IP6T" -w ${wait_sec} -t nat -L PREROUTING >/dev/null 2>&1; then
  while "\$IP6T" -w ${wait_sec} -t nat -D PREROUTING -p udp -m addrtype --dst-type LOCAL --dport ${q_range} -m comment --comment ${q_comment} -j REDIRECT --to-ports ${q_port} >/dev/null 2>&1; do :; done
  while "\$IP6T" -w ${wait_sec} -t nat -D PREROUTING -p udp --dport ${q_range} -m comment --comment ${q_comment} -j REDIRECT --to-ports ${q_port} >/dev/null 2>&1; do :; done
  "\$IP6T" -w ${wait_sec} -t nat -A PREROUTING -p udp -m addrtype --dst-type LOCAL --dport ${q_range} -m comment --comment ${q_comment} -j REDIRECT --to-ports ${q_port} || true
fi
EOF
}

# ---------------------------------------------------------------------------
# Tool path resolution
#
# systemd Exec* directives and the emitted helper scripts cannot use PATH
# lookup, so the absolute paths they need are resolved here instead of being
# hardcoded. The fallback keeps the previous path when the tool is not on PATH
# yet, which is the normal case before its package is installed.
# ---------------------------------------------------------------------------

tool_path() {
  local name="${1:-}" fallback="${2:-}" resolved
  [[ -n "$name" ]] || return 1
  resolved="$(command -v "$name" 2>/dev/null || true)"
  if [[ -n "$resolved" ]]; then
    printf '%s' "$resolved"
  else
    printf '%s' "$fallback"
  fi
}


APP_NAME="vless-xhttp-reality-self"
APP_VERSION="0.24.1"
FSCARMEN_SING_BOX_URL="${FSCARMEN_SING_BOX_URL:-https://raw.githubusercontent.com/fscarmen/sing-box/main/sing-box.sh}"
FSCARMEN_HY2_PORT_HOPPING_RANGE="${FSCARMEN_HY2_PORT_HOPPING_RANGE:-50000:51000}"
THREE_X_UI_INSTALL_URL="https://raw.githubusercontent.com/mhsanaei/3x-ui/master/install.sh"
S_UI_INSTALL_URL="https://raw.githubusercontent.com/alireza0/s-ui/master/install.sh"
INSTALL_SCRIPT="/usr/local/bin/${APP_NAME}.sh"
INSTALL_LOCK_DIR="/run/${APP_NAME}"
INSTALL_LOCK_FILE="${INSTALL_LOCK_DIR}/install.lock"
INSTALL_LOCK_MENU_WAIT_SECONDS="${VXR_INSTALL_LOCK_MENU_WAIT_SECONDS:-180}"
# Ubuntu's unattended-upgrades may hold dpkg's frontend lock during the first
# boot. Let APT wait for it instead of failing the whole installation.
APT_LOCK_TIMEOUT_SECONDS="${VXR_APT_LOCK_TIMEOUT_SECONDS:-600}"

# Absolute paths for systemd Exec* directives and emitted helper scripts. Those
# contexts have no PATH lookup, so each one is resolved once through tool_path
# with the Debian/Ubuntu location as the fallback.
BASH_BIN="$(tool_path bash /bin/bash)"
PYTHON_BIN="$(tool_path python3 /usr/bin/python3)"
RM_BIN="$(tool_path rm /bin/rm)"
INSTALL_BIN="$(tool_path install /usr/bin/install)"

# Upstream release configuration:
# - sing-box defaults to "latest" (dynamically resolves SagerNet/sing-box latest
#   stable release + GitHub API SHA256 digest, with verified 1.14.10 fallback).
#   Set SING_BOX_VERSION=1.14.10 (or any tag) to pin a specific version.
# - acme.sh and cloudflared use security-reviewed pinned releases + SHA256.
SING_BOX_VERSION="${SING_BOX_VERSION:-latest}"
SING_BOX_FALLBACK_VERSION="1.14.10"
SING_BOX_DEFAULT_VERSION="${SING_BOX_FALLBACK_VERSION}"
SING_BOX_RESOLVED_VERSION=""
ACME_SH_VERSION="${ACME_SH_VERSION:-3.1.8}"
ACME_SH_DEFAULT_VERSION="3.1.8"
ACME_SH_DEFAULT_SHA256="86aaff8ad8b4fd1c93a3fd376d2f7a90640d904fd84ccb28fdb60bdd72a1a3a7"
ACME_SH_ARCHIVE_SHA256="${ACME_SH_ARCHIVE_SHA256:-}"
CLOUDFLARED_VERSION="${CLOUDFLARED_VERSION:-2026.12.2}"
CLOUDFLARED_DEFAULT_VERSION="2026.12.2"
XANMOD_KEY_FINGERPRINT="D38D7D1DA1349567ADED882D86F7D09EE734E623"

NODE_NAME_VLESS="vless+tcp-reality"
NODE_NAME_HY2="hy2"
NODE_NAME_ANYTLS="anytls"
NODE_NAME_ARGO="argo"
NODE_NAME_SS2022="ss2022"
ARGO_CLIENT_FINGERPRINT="chrome"
# Argo 客户端连接地址（Cloudflare 优选 IP / 域名）。这里只是内置兜底值，
# 实际生效值按以下优先级解析：VXR_ARGO_EDGE_SERVER 环境变量 >
# 状态文件 install.env 中的 ARGO_EDGE_SERVER > ${STATE_DIR}/argo-edge-server
# > 本默认值。菜单 “Argo 优选地址 / SNI / 隧道设置” 可交互修改。
ARGO_EDGE_SERVER_DEFAULT="www.cloudflare.com"
ARGO_EDGE_SERVER=""
# Candidate Cloudflare edge hostnames probed by menu 17 -> "auto pick".
# Override with a space-separated list via VXR_ARGO_EDGE_CANDIDATES.
ARGO_EDGE_CANDIDATES="${VXR_ARGO_EDGE_CANDIDATES:-www.cloudflare.com engage.cloudflareclient.com cloudflare-ech.com www.visa.com www.speedtest.net}"
ARGO_NAMED_DEFAULT_LOCAL_PORT="18080"

# Unit file location for this host's init system (systemd: /etc/systemd/system,
# OpenRC/SysV: /etc/init.d). Resolved once through the svc_* adapter.
UNIT_DIR="$(svc_unit_dir)"

STATE_DIR="/etc/${APP_NAME}"
STATE_FILE="${STATE_DIR}/install.env"
CHAIN_DIR="${STATE_DIR}/vless-socks5-chain"
CHAIN_PROFILES_FILE="${CHAIN_DIR}/profiles.json"
CHAIN_MAX_PROFILES=20
REALITY_SNI_DEFAULT="www.amd.com"
CHAIN_DEFAULT_SNI="${REALITY_SNI_DEFAULT}"
# Curated Mainland-China-accessible, non-Cloudflare, TLS 1.3 + HTTP/2 verified
# REALITY SNI candidates (classic enterprise + low-profile/niche targets).
# Override with a space-separated list via VXR_REALITY_SNI_CANDIDATES.
REALITY_SNI_CANDIDATES="${VXR_REALITY_SNI_CANDIDATES:-www.amd.com itunes.apple.com swdist.apple.com www.microsoft.com www.nvidia.com www.oracle.com www.dell.com www.samsung.com www.sony.com www.ti.com www.nxp.com www.microchip.com www.micron.com www.westerndigital.com www.crucial.com www.logitech.com www.synology.com www.canon.com www.epson.com www.yamaha.com www.roland.com www.zebra.com www.siemens.com www.bosch.com www.abb.com www.schneider-electric.com www.honeywell.com www.omron.com www.keyence.com www.mathworks.com www.autodesk.com www.jetbrains.com www.qt.io www.sap.com www.ieee.org www.dhl.com www.maersk.com www.volvo.com www.toyota.com}"
ARGO_SERVICE_USER="vxr-argo"
ARGO_SERVICE_GROUP="vxr-argo"
ARGO_STATE_NAME="${APP_NAME}-argo"
ARGO_STATE_DIR="/var/lib/${ARGO_STATE_NAME}"
ARGO_BOOT_LOG="${ARGO_STATE_DIR}/argo.log"

SING_BOX_BIN="/usr/local/bin/sing-box"
SING_BOX_DIR="/etc/sing-box"
SING_BOX_CFG="${SING_BOX_DIR}/config.json"
SING_BOX_SERVICE="sing-box.service"

XRAY_CFG="/usr/local/etc/xray/config.json"

NGINX_CFG="/etc/nginx/conf.d/${APP_NAME}.conf"
NGINX_REALIP_CFG="/etc/nginx/conf.d/${APP_NAME}-realip.conf"

WEB_ROOT="/var/www/${APP_NAME}"
SSL_DIR="/etc/ssl/${APP_NAME}"
CERT_RELOAD_HOOK="/usr/local/sbin/${APP_NAME}-reload-cert-consumers"

CLIENT_JSON="/root/${APP_NAME}-client.json"
SHARE_TXT="/root/${APP_NAME}-share.txt"
SUB_RAW_TXT="/root/${APP_NAME}-subscription-raw.txt"
SUB_B64_TXT="/root/${APP_NAME}-subscription-base64.txt"
NODE_QR_PNG="/root/${APP_NAME}-node-qr.png"
COMBO_SUB_RAW_TXT="/root/${APP_NAME}-all-subscription-raw.txt"
COMBO_SUB_B64_TXT="/root/${APP_NAME}-all-subscription-base64.txt"
COMBO_QR_PNG="/root/${APP_NAME}-all-subscription-qr.png"
CHAIN_SUB_RAW_TXT="/root/${APP_NAME}-socks5-chain-subscription-raw.txt"
CHAIN_SUB_B64_TXT="/root/${APP_NAME}-socks5-chain-subscription-base64.txt"

HYSTERIA_CFG="/etc/hysteria/config.yaml"
HY2_CLIENT_YAML="/root/${APP_NAME}-hy2-client.yaml"
HY2_CLIENT_OFFICIAL_YAML="/root/${APP_NAME}-hy2-official-client.yaml"
HY2_CLIENT_SINGBOX_JSON="/root/${APP_NAME}-hy2-singbox-client.json"
HY2_SHARE_TXT="/root/${APP_NAME}-hy2-share.txt"
HY2_SUB_RAW_TXT="/root/${APP_NAME}-hy2-subscription-raw.txt"
HY2_SUB_NOHOP_RAW_TXT="/root/${APP_NAME}-hy2-subscription-nohop-raw.txt"
HY2_SUB_B64_TXT="/root/${APP_NAME}-hy2-subscription-base64.txt"
HY2_QR_PNG="/root/${APP_NAME}-hy2-node-qr.png"
HY2_SERVICE="hysteria-server.service"
HY2_CERT_FILE="/etc/hysteria/cert.crt"
HY2_KEY_FILE="/etc/hysteria/private.key"
HY2_CLIENT_UP_MBPS="100"
HY2_CLIENT_DOWN_MBPS="1000"

MIHOMO_ANYTLS_DIR="/etc/mihomo-anytls"
MIHOMO_ANYTLS_SERVICE="mihomo-anytls.service"
ANYTLS_CLIENT_YAML="/root/${APP_NAME}-anytls-clash-client.yaml"
ANYTLS_SHARE_TXT="/root/${APP_NAME}-anytls-share.txt"
ANYTLS_SUB_RAW_TXT="/root/${APP_NAME}-anytls-subscription-raw.txt"
ANYTLS_SUB_B64_TXT="/root/${APP_NAME}-anytls-subscription-base64.txt"
ANYTLS_QR_PNG="/root/${APP_NAME}-anytls-node-qr.png"

MIHOMO_SS2022_DIR="/etc/mihomo-ss2022"
MIHOMO_SS2022_SERVICE="mihomo-ss2022.service"
SS2022_CIPHER="2022-blake3-aes-256-gcm"
SS2022_CLIENT_YAML="/root/${APP_NAME}-ss2022-clash-client.yaml"
SS2022_SHARE_TXT="/root/${APP_NAME}-ss2022-share.txt"
SS2022_SUB_RAW_TXT="/root/${APP_NAME}-ss2022-subscription-raw.txt"
SS2022_SUB_B64_TXT="/root/${APP_NAME}-ss2022-subscription-base64.txt"
SS2022_QR_PNG="/root/${APP_NAME}-ss2022-node-qr.png"

SUBSCRIPTION_DIR="${STATE_DIR}/subscription"
SUB_URI_RAW_TXT="${SUBSCRIPTION_DIR}/raw.txt"
SUB_URI_B64_TXT="${SUBSCRIPTION_DIR}/base64.txt"
SUB_CLASH_YAML="${SUBSCRIPTION_DIR}/clash.yaml"
SUB_CLASH_COMPAT_YAML="${SUBSCRIPTION_DIR}/clash-compatible.yaml"
SUB_CLASH_STABLE_YAML="${SUBSCRIPTION_DIR}/clash-stable.yaml"
SUB_INDEX_HTML="${SUBSCRIPTION_DIR}/index.html"
SUB_PATH_FILE="${SUBSCRIPTION_DIR}/.sub-path"
SUB_SERVER_SCRIPT="/usr/local/bin/${APP_NAME}-subscription-server.py"
SUB_SERVICE="${APP_NAME}-subscription.service"
SUB_SERVICE_USER="${APP_NAME}-sub"
SUB_SERVICE_GROUP="${APP_NAME}-sub"

VPNGATE_DIR="${STATE_DIR}/egress"
VPNGATE_LEGACY_DIR="${STATE_DIR}/vpngate"
VPNGATE_SCRIPT="/usr/local/bin/${APP_NAME}-egress-pool"
VPNGATE_LEGACY_SCRIPT="/usr/local/bin/${APP_NAME}-vpngate-top20"
VPNGATE_SERVICE="${APP_NAME}-egress-pool.service"
VPNGATE_LEGACY_SERVICE="${APP_NAME}-vpngate-top20.service"
VPNGATE_DEFAULT_TOP_N="20"
VPNGATE_DEFAULT_PORT_START="33300"
VPNGATE_DEFAULT_PORT_END="33499"
VPNGATE_DEFAULT_MIN_UPTIME_DAYS="7"

# Optional L2TP/IPsec VPN and authenticated SOCKS5 services. Kept in their own
# state/configuration paths so they can be installed and removed independently
# of the sing-box profile. (Legacy PPTP paths kept only for uninstall cleanup.)
L2TP_PPTP_DIR="${STATE_DIR}/l2tp-pptp"
L2TP_PPTP_MARKER="${L2TP_PPTP_DIR}/installed"
L2TP_PPTP_META="${L2TP_PPTP_DIR}/meta.env"
L2TP_PPTP_USERS_FILE="/etc/ppp/chap-secrets"
L2TP_PPTP_IPSEC_CONF="/etc/ipsec.conf"
L2TP_PPTP_IPSEC_SECRETS="/etc/ipsec.secrets"
L2TP_PPTP_XL2TPD_CONF="/etc/xl2tpd/xl2tpd.conf"
L2TP_PPTP_XL2TPD_OPTIONS="/etc/ppp/options.xl2tpd"
L2TP_PPTP_PPTPD_CONF="/etc/pptpd.conf"
L2TP_PPTP_PPTPD_OPTIONS="/etc/ppp/pptpd-options"
L2TP_PPTP_SYSCTL="/etc/sysctl.d/99-${APP_NAME}-l2tp-pptp.conf"
L2TP_PPTP_USER_MARKER="# ${APP_NAME} l2tp-pptp"
L2TP_PPTP_L2TP_SERVICE="xl2tpd.service"
L2TP_PPTP_PPTP_SERVICE="pptpd.service"
L2TP_PPTP_PPTPD_UNIT="${UNIT_DIR}/${L2TP_PPTP_PPTP_SERVICE}"
L2TP_PPTP_PPTPD_SOURCE_MARKER="${L2TP_PPTP_DIR}/pptpd-source-installed"
L2TP_PPTP_MODULES_FILE="/etc/modules-load.d/${APP_NAME}-l2tp-pptp.conf"
L2TP_PPTP_FIREWALL_SERVICE="${APP_NAME}-l2tp-pptp-firewall.service"
L2TP_PPTP_FIREWALL_UNIT="${UNIT_DIR}/${L2TP_PPTP_FIREWALL_SERVICE}"
L2TP_PPTP_PSK=""
L2TP_PPTP_IFACE=""
L2TP_PPTP_FORWARD_BEFORE=""
L2TP_PPTP_INITIAL_USER_CREATED="0"

SOCKS5_DIR="${STATE_DIR}/socks5"
SOCKS5_MARKER="${SOCKS5_DIR}/installed"
SOCKS5_META="${SOCKS5_DIR}/meta.env"
SOCKS5_USERS_FILE="${SOCKS5_DIR}/users.tsv"
SOCKS5_CONFIG="${SOCKS5_DIR}/config.json"
SOCKS5_SERVICE="${APP_NAME}-socks5.service"
SOCKS5_UNIT="${UNIT_DIR}/${SOCKS5_SERVICE}"
SOCKS5_SERVICE_USER="${APP_NAME}-socks"
SOCKS5_SERVICE_GROUP="${APP_NAME}-socks"
SOCKS5_LEGACY_CONFIG="/etc/danted.conf"
SOCKS5_LEGACY_CONFIG_BACKUP="${SOCKS5_DIR}/danted.conf.backup"
SOCKS5_LEGACY_USERS_FILE="${SOCKS5_DIR}/users"
SOCKS5_LEGACY_SERVICE="danted.service"
SOCKS5_DEFAULT_PORT="1080"
SOCKS5_PORT=""
SOCKS5_SERVICE_USER_CREATED="0"
SOCKS5_SERVICE_GROUP_CREATED="0"
SOCKS5_INITIAL_USER_CREATED="0"

CLOUDFLARED_BIN="/usr/local/bin/cloudflared"
ARGO_TOKEN_FILE="${STATE_DIR}/argo-token"
ARGO_EDGE_SERVER_FILE="${STATE_DIR}/argo-edge-server"

HY2_PORTHOP_ADD="/usr/local/sbin/${APP_NAME}-hy2-porthop-add"
HY2_PORTHOP_DEL="/usr/local/sbin/${APP_NAME}-hy2-porthop-del"
ARGO_SERVICE="${APP_NAME}-argo.service"
ARGO_REFRESH_SERVICE="${APP_NAME}-argo-refresh.service"
ARGO_REFRESH_TIMER="${APP_NAME}-argo-refresh.timer"
ARGO_REFRESH_PATH="${APP_NAME}-argo-refresh.path"
ARGO_SHARE_TXT="/root/${APP_NAME}-argo-share.txt"
ARGO_SUB_RAW_TXT="/root/${APP_NAME}-argo-subscription-raw.txt"
ARGO_SUB_B64_TXT="/root/${APP_NAME}-argo-subscription-base64.txt"
ARGO_QR_PNG="/root/${APP_NAME}-argo-node-qr.png"

BACKUP_ROOT="/root/${APP_NAME}-backup"
BBR_SYSCTL="/etc/sysctl.d/99-${APP_NAME}-bbr.conf"
DUAL_STACK_SYSCTL="/etc/sysctl.d/99-${APP_NAME}-dual-stack.conf"
XANMOD_KEYRING="/etc/apt/keyrings/xanmod-archive-keyring.gpg"
XANMOD_APT_LIST="/etc/apt/sources.list.d/xanmod-release.list"
XRAY_SERVICE_TUNING_DIR="${UNIT_DIR}/xray.service.d"
XRAY_SERVICE_TUNING="${XRAY_SERVICE_TUNING_DIR}/10-${APP_NAME}-limits.conf"
SING_BOX_SERVICE_TUNING_DIR="${UNIT_DIR}/${SING_BOX_SERVICE}.d"
SING_BOX_SERVICE_TUNING="${SING_BOX_SERVICE_TUNING_DIR}/10-${APP_NAME}-limits.conf"
MIHOMO_ANYTLS_SERVICE_TUNING_DIR="${UNIT_DIR}/${MIHOMO_ANYTLS_SERVICE}.d"
MIHOMO_ANYTLS_SERVICE_TUNING="${MIHOMO_ANYTLS_SERVICE_TUNING_DIR}/10-${APP_NAME}-limits.conf"
MIHOMO_SS2022_SERVICE_TUNING_DIR="${UNIT_DIR}/${MIHOMO_SS2022_SERVICE}.d"
MIHOMO_SS2022_SERVICE_TUNING="${MIHOMO_SS2022_SERVICE_TUNING_DIR}/10-${APP_NAME}-limits.conf"

DEFAULT_TARGET_PORT="8443"
TARGET_PORT="$DEFAULT_TARGET_PORT"

ACME_SH="/root/.acme.sh/acme.sh"

DOMAIN=""
EMAIL=""
UUID=""
XHTTP_PATH=""
SHORT_ID=""
PRIVATE_KEY=""
PUBLIC_KEY=""
VLESS_SERVER_ADDR=""
CHAIN_SERVER_ADDR=""
VLESS_SNI=""
VLESS_FLOW=""
VLESS_HANDSHAKE_SERVER=""
VLESS_HANDSHAKE_PORT=""

curl_fsSL() {
  local url="$1"
  shift
  curl -fsSL --proto '=https' --proto-redir '=https' --tlsv1.2 \
    --connect-timeout 15 --max-time "${VXR_CURL_MAX_TIME:-180}" \
    --retry 3 --retry-delay 2 "$@" -- "$url"
}

format_uri_host() {
  local host="${1:-}"
  host="${host#[}"
  host="${host%]}"
  if [[ "$host" == *:* ]]; then
    printf '[%s]' "$host"
  else
    printf '%s' "$host"
  fi
}

verify_sha256() {
  local file="$1" expected="${2,,}" label="${3:-download}"
  local actual

  [[ -f "$file" && -r "$file" ]] || {
    red "${label} 文件不存在或不可读，拒绝安装。"
    return 1
  }
  [[ "$expected" =~ ^[0-9a-f]{64}$ ]] || {
    red "${label} 缺少合法的 SHA256，拒绝安装。"
    return 1
  }
  actual="$(sha256sum -- "$file" | awk '{print tolower($1)}')"
  if [[ "$actual" != "$expected" ]]; then
    red "${label} SHA256 校验失败。"
    red "expected: ${expected}"
    red "actual:   ${actual}"
    return 1
  fi
}

read_sha256_file() {
  local file="$1" expected_name="${2:-}" line hash name
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    [[ -n "$line" ]] || continue
    read -r hash name <<< "$line" || continue
    hash="${hash,,}"
    name="${name#\*}"
    name="${name#./}"
    [[ "$hash" =~ ^[0-9a-f]{64}$ ]] || continue
    if [[ -z "$expected_name" || -z "$name" || "$name" == "$expected_name" ]]; then
      printf '%s' "$hash"
      return 0
    fi
  done < "$file"
  return 1
}

acquire_install_lock() {
  local wait_seconds="${1:-0}"

  require_root
  if [[ "${VXR_LOCK_HELD_PID:-}" == "$$" ]]; then
    return 0
  fi
  command -v flock >/dev/null 2>&1 || {
    red "缺少 flock（util-linux），无法安全执行并发安装/维护。"
    return 1
  }
  [[ "$wait_seconds" =~ ^[0-9]+$ ]] || {
    red "安装锁等待时间无效。"
    return 1
  }
  install -d -m 0700 -o root -g root "$INSTALL_LOCK_DIR"
  exec 199>"$INSTALL_LOCK_FILE"
  if (( wait_seconds > 0 )); then
    if ! flock -w "$wait_seconds" 199; then
      red "等待另一个 ${APP_NAME} 安装或维护任务结束超时。"
      return 1
    fi
  elif ! flock -n 199; then
    red "另一个 ${APP_NAME} 安装或维护任务正在运行。"
    return 1
  fi
  VXR_LOCK_HELD_PID="$$"
}

run_with_install_lock() {
  local rc=0
  set +e
  (
    set -Eeuo pipefail
    if ! acquire_install_lock "$INSTALL_LOCK_MENU_WAIT_SECONDS"; then
      yellow "本次操作未执行，请稍后重试。"
      exit 75
    fi
    "$@"
  )
  rc=$?
  set -e
  return "$rc"
}

run_menu_action() {
  local rc=0
  set +e
  (
    trap - ERR
    set -Eeuo pipefail
    "$@"
  )
  rc=$?
  set -e
  if (( rc != 0 && rc != 75 )); then
    yellow "该操作未完成（退出码: ${rc}），已返回主菜单。"
  fi
  return 0
}

run_locked_menu_action() {
  local rc=0
  run_with_install_lock "$@" || rc=$?
  if (( rc != 0 && rc != 75 )); then
    yellow "该操作未完成（退出码: ${rc}），已返回主菜单。"
  fi
  return 0
}

normalize_and_validate_domain() {
  local input="${1:-}" label last_label
  local -a labels=()

  input="${input%.}"
  input="${input,,}"
  [[ -n "$input" && ${#input} -le 253 ]] || return 1
  [[ "$input" == *.* && "$input" != .* && "$input" != *. && "$input" != *..* ]] || return 1
  [[ "$input" != *://* && "$input" != */* && "$input" != *:* ]] || return 1
  [[ "$input" != *$'\n'* && "$input" != *$'\r'* && "$input" != *$'\t'* && "$input" != *' '* ]] || return 1

  IFS='.' read -r -a labels <<< "$input"
  [[ ${#labels[@]} -ge 2 ]] || return 1
  for label in "${labels[@]}"; do
    [[ ${#label} -ge 1 && ${#label} -le 63 ]] || return 1
    [[ "$label" =~ ^[a-z0-9]([a-z0-9-]*[a-z0-9])?$ ]] || return 1
  done
  last_label="${labels[${#labels[@]}-1]}"
  [[ "$last_label" =~ ^([a-z]{2,63}|xn--[a-z0-9-]{2,59})$ ]] || return 1
  printf '%s' "$input"
}

sing_box_detect_arch() {
  case "$(uname -m)" in
    x86_64|amd64) printf 'amd64' ;;
    aarch64|arm64) printf 'arm64' ;;
    armv7l|armv7) printf 'armv7' ;;
    i386|i686) printf '386' ;;
    riscv64) printf 'riscv64' ;;
    *) return 1 ;;
  esac
}

sing_box_pinned_sha256() {
  local version="$1" arch="$2"
  [[ "$version" == "$SING_BOX_FALLBACK_VERSION" ]] || return 1
  case "$arch" in
    amd64) printf '735c69efe07748af75f29ab5cb6c75b233980cc8591cb8439b037e2d1d1d00ef' ;;
    arm64) printf '93eb704158172adbc85b44670a3dc547db43efd4613a99400e84fdc079de7578' ;;
    armv7) printf '5f33cc0f630952d4440ab578e52155c58db344dfaaae1375c91af99ae8f40f4f' ;;
    386) printf '39051cf7d85e3aef7014da400f612a0ead7d953250b73864cf7686a4040dacbd' ;;
    riscv64) printf 'b1d16d658fd1f22fd25953e13e73a8a6ad10242ff79f47b58c33c5cd5b8d0eab' ;;
    *) return 1 ;;
  esac
}

# Resolves sing-box release metadata as: "<version> <arch> <sha256> <url>"
# Supports:
#   - SING_BOX_VERSION=latest (default): queries GitHub Releases API /latest and
#     extracts the official asset SHA256 digest, falling back to verified 1.14.10.
#   - SING_BOX_VERSION=X.Y.Z: uses pinned digest / SING_BOX_SHA256 / GitHub tag API.
sing_box_asset_info() {
  local arch requested version api_url json tag asset url digest pinned
  arch="$(sing_box_detect_arch)" || return 1
  requested="${SING_BOX_VERSION:-latest}"
  requested="${requested#v}"

  if [[ "$requested" == "latest" ]]; then
    api_url="https://api.github.com/repos/SagerNet/sing-box/releases/latest"
    if command -v jq >/dev/null 2>&1 && json="$(curl_fsSL -H 'Accept: application/vnd.github+json' "$api_url" 2>/dev/null || true)" \
      && [[ -n "$json" ]] && jq -e '.tag_name and (.prerelease == false)' <<<"$json" >/dev/null 2>&1; then
      tag="$(jq -r '.tag_name' <<<"$json")"
      version="${tag#v}"
      asset="sing-box-${version}-linux-${arch}.tar.gz"
      url="$(jq -r --arg name "$asset" '.assets[] | select(.name == $name) | .browser_download_url' <<<"$json" | head -n 1)"
      digest="$(jq -r --arg name "$asset" '.assets[] | select(.name == $name) | (.digest // "")' <<<"$json" | head -n 1)"
      digest="${digest#sha256:}"
      digest="${digest,,}"
      if [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$url" == https://github.com/SagerNet/sing-box/releases/download/* && "$digest" =~ ^[0-9a-f]{64}$ ]]; then
        printf '%s %s %s %s' "$version" "$arch" "$digest" "$url"
        return 0
      fi
    fi
    # Fallback to verified pinned release when GitHub API is rate-limited or offline.
    version="$SING_BOX_FALLBACK_VERSION"
    pinned="$(sing_box_pinned_sha256 "$version" "$arch")" || return 1
    asset="sing-box-${version}-linux-${arch}.tar.gz"
    url="https://github.com/SagerNet/sing-box/releases/download/v${version}/${asset}"
    yellow "GitHub API 获取最新 sing-box 版本受限或超时，回退到已校验稳定版 v${version}。" >&2
    printf '%s %s %s %s' "$version" "$arch" "$pinned" "$url"
    return 0
  fi

  [[ "$requested" =~ ^[0-9]+\.[0-9]+\.[0-9]+([._-][A-Za-z0-9.-]+)?$ ]] || return 1
  asset="sing-box-${requested}-linux-${arch}.tar.gz"
  url="https://github.com/SagerNet/sing-box/releases/download/v${requested}/${asset}"
  if [[ -n "${SING_BOX_SHA256:-}" ]]; then
    [[ "${SING_BOX_SHA256}" =~ ^[0-9A-Fa-f]{64}$ ]] || return 1
    printf '%s %s %s %s' "$requested" "$arch" "${SING_BOX_SHA256,,}" "$url"
    return 0
  fi
  if pinned="$(sing_box_pinned_sha256 "$requested" "$arch" 2>/dev/null)"; then
    printf '%s %s %s %s' "$requested" "$arch" "$pinned" "$url"
    return 0
  fi
  api_url="https://api.github.com/repos/SagerNet/sing-box/releases/tags/v${requested}"
  if command -v jq >/dev/null 2>&1 && json="$(curl_fsSL -H 'Accept: application/vnd.github+json' "$api_url" 2>/dev/null || true)" \
    && [[ -n "$json" ]] && jq -e '.assets' <<<"$json" >/dev/null 2>&1; then
    digest="$(jq -r --arg name "$asset" '.assets[] | select(.name == $name) | (.digest // "")' <<<"$json" | head -n 1)"
    digest="${digest#sha256:}"
    digest="${digest,,}"
    if [[ "$digest" =~ ^[0-9a-f]{64}$ ]]; then
      printf '%s %s %s %s' "$requested" "$arch" "$digest" "$url"
      return 0
    fi
  fi
  return 1
}

cloudflared_asset_info() {
  local asset
  case "$(uname -m)" in
    x86_64|amd64) asset="cloudflared-linux-amd64" ;;
    aarch64|arm64) asset="cloudflared-linux-arm64" ;;
    armv7l|armv7|armv6l|armv6) asset="cloudflared-linux-arm" ;;
    i386|i686) asset="cloudflared-linux-386" ;;
    *) return 1 ;;
  esac

  if [[ "$CLOUDFLARED_VERSION" != "$CLOUDFLARED_DEFAULT_VERSION" ]]; then
    [[ "${CLOUDFLARED_SHA256:-}" =~ ^[0-9A-Fa-f]{64}$ ]] || return 1
    printf '%s %s' "$asset" "${CLOUDFLARED_SHA256,,}"
    return 0
  fi
  case "$asset" in
    cloudflared-linux-amd64) printf '%s %s' "$asset" "758796d8fdea3c095a6899865e50a7a80b99d12d63a6e0e881ac14dcb1da51c2" ;;
    cloudflared-linux-arm64) printf '%s %s' "$asset" "4dcab96c353485a9b7f3919c2762f2875560553469460c821a696b6f16e2d947" ;;
    cloudflared-linux-arm) printf '%s %s' "$asset" "e175a36a85d351d0eb2078bd1f7b7b1ce65330644ab85ce30849244f4eb60010" ;;
    cloudflared-linux-386) printf '%s %s' "$asset" "ebd67ce26bd6853563b4c1d54ab08f9a48dae125a5de07fd3274c9e1dccc85a2" ;;
  esac
}
INSTALL_MODE="fake"
LAST_BACKUP_DIR=""
MIGRATION_BACKUP_DIR=""
HY2_ENABLED="0"
HY2_PORT=""
HY2_PASSWORD=""
HY2_OBFS_ENABLED="0"
HY2_OBFS_PASSWORD=""
HY2_MASQUERADE_URL="https://maimai.sega.jp"
HY2_SERVER_ADDR=""
HY2_TLS_SNI=""
HY2_PORT_RANGE=""
ANYTLS_ENABLED="0"
ANYTLS_PORT=""
ANYTLS_PASSWORD=""
ANYTLS_SERVER_ADDR=""
ANYTLS_TLS_SNI=""
SS2022_ENABLED="0"
SS2022_PORT=""
SS2022_PASSWORD=""
SS2022_ORIGIN_USER="origin"
SS2022_ORIGIN_PASSWORD=""
SS2022_SERVER_ADDR=""
SUB_ENABLED="0"
SUB_PORT=""
SUB_PATH=""
SUB_SERVICE_USER_CREATED="0"
SUB_SERVICE_GROUP_CREATED="0"
ARGO_ENABLED="0"
ARGO_LOCAL_PORT=""
ARGO_UUID=""
ARGO_WS_PATH=""
ARGO_DOMAIN=""
ARGO_TUNNEL_MODE="quick"
ARGO_FIXED_DOMAIN=""
ARGO_TUNNEL_TOKEN=""
ARGO_PROTOCOL="http2"
ARGO_EDGE_IP_VERSION="auto"
ARGO_EDGE_SNI_MODE="tunnel"
ARGO_EDGE_SNI=""
ARGO_SERVICE_USER_CREATED="0"
ARGO_SERVICE_GROUP_CREATED="0"
BBRV3_REBOOT_REQUIRED="0"
SING_BOX_VERSION_PRINTED="0"
SING_BOX_BINARY_VERIFIED="0"
CLOUDFLARED_BINARY_VERIFIED="0"
ACME_BINARY_VERIFIED="0"
ACME_HTTP01_HAS_AAAA="0"
DIRECT_SERVER_ADDR=""
declare -a ACME_STANDALONE_LISTEN_ARGS=()
AUTO_ROLLBACK_ARMED="0"
AUTO_ROLLBACK_DIR=""
ROLLBACK_IN_PROGRESS="0"

green()  { printf '\033[32m%s\033[0m\n' "$*"; }
yellow() { printf '\033[33m%s\033[0m\n' "$*"; }
red()    { printf '\033[31m%s\033[0m\n' "$*"; }
cyan()   { printf '\033[36m%s\033[0m\n' "$*"; }

colorize_service_state() {
  case "${1:-unknown}" in
    active|running|enabled) printf '\033[32m%s\033[0m' "$1" ;;
    failed|dead|inactive|disabled|masked) printf '\033[31m%s\033[0m' "$1" ;;
    *) printf '\033[33m%s\033[0m' "${1:-unknown}" ;;
  esac
}

on_error() {
  local exit_code=$?

  trap - ERR
  if [[ "$BASH_COMMAND" == "("* ]]; then
    exit "$exit_code"
  fi
  if [[ "$exit_code" -eq 1 && ( "$BASH_COMMAND" == read[[:space:]]* || "$BASH_COMMAND" == read ) ]]; then
    red "标准输入已结束（EOF），无法继续交互式输入，已停止。"
    red "请在交互终端中重新运行脚本，或确保自动化脚本提供了足够的输入。"
  else
    red "脚本执行失败，行号: ${BASH_LINENO[0]:-unknown}，退出码: ${exit_code}"
  fi
  exit "$exit_code"
}

trap on_error ERR

on_exit() {
  local exit_code=$? restore_rc=0 sentinel=""

  [[ "$exit_code" -ne 0 ]] || return 0
  trap - ERR EXIT INT TERM HUP

  if [[ "${AUTO_ROLLBACK_ARMED}" == "1" && "${ROLLBACK_IN_PROGRESS}" != "1" \
    && -n "${AUTO_ROLLBACK_DIR}" && -d "${AUTO_ROLLBACK_DIR}" ]]; then
    sentinel="${AUTO_ROLLBACK_DIR}/.rollback-done"
    if [[ ! -f "$sentinel" ]]; then
      red "脚本以退出码 ${exit_code} 中断，开始执行事务回滚。"
      yellow "尝试自动回滚到: ${AUTO_ROLLBACK_DIR}"
      ROLLBACK_IN_PROGRESS="1"
      ACME_STOPPED_WEB_SERVICES=()
      set +e
      ( trap - ERR; set -Eeuo pipefail; restore_backup_dir "$AUTO_ROLLBACK_DIR" )
      restore_rc=$?
      set -e
      if [[ "$restore_rc" -eq 0 ]]; then
        : > "$sentinel" 2>/dev/null || true
        green "自动回滚完成"
      else
        red "自动回滚失败，请手动检查备份: ${AUTO_ROLLBACK_DIR}"
      fi
      return 0
    fi
  fi

  if declare -p ACME_STOPPED_WEB_SERVICES >/dev/null 2>&1 \
    && [[ "${#ACME_STOPPED_WEB_SERVICES[@]}" -gt 0 ]]; then
    restore_web_services_after_acme || red "ACME 中断后未能恢复全部 Web 服务。"
  fi
  return 0
}

trap on_exit EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

pause() {
  # stdin may already be at EOF (for example `install.sh menu </dev/null`,
  # `curl | bash` without a TTY, or an automation pipeline that ran out of
  # answers).  A skipped "press enter" must not trip the ERR trap and report
  # a bogus failure after an otherwise successful action.
  read -r -p "按回车继续..." _ || true
}

prompt_reboot_for_bbrv3() {
  local ans=""

  echo
  yellow "BBRv3 内核已安装，新内核必须重启 VPS 后才会生效。"
  yellow "请确认节点信息已保存；按回车立即重启，输入 n 稍后手动重启。"
  read -r -p "立即重启？[Y/n]: " ans || return 0
  if [[ -z "$ans" || "$ans" =~ ^[Yy]$ ]]; then
    sync || true
    yellow "正在重启 VPS..."
    svc_reboot
    exit 0
  fi

  yellow "已取消自动重启。稍后执行 reboot 后，菜单 6 可查看 kernel / tcp_cc。"
}

require_root() {
  if [[ ${EUID} -ne 0 ]]; then
    red "请用 root 运行"
    exit 1
  fi
}

require_supported_os() {
  local os_info os_id os_id_like os_pretty

  if [[ ! -r /etc/os-release ]]; then
    red "无法识别系统版本"
    exit 1
  fi

  os_info="$( (
    ID=""; ID_LIKE=""; PRETTY_NAME=""
    # shellcheck disable=SC1091
    . /etc/os-release
    printf '%s\t%s\t%s' "${ID:-}" "${ID_LIKE:-}" "${PRETTY_NAME:-unknown}"
  ) )"
  IFS=$'\t' read -r os_id os_id_like os_pretty <<< "$os_info"

  if ! pkg_manager_is_apt; then
    red "当前脚本仅支持 Debian / Ubuntu（apt 系）"
    exit 1
  fi
  if ! svc_supports_units; then
    red "当前系统未检测到运行中的 systemd，无法继续安装。"
    exit 1
  fi

  case " ${os_id} ${os_id_like} " in
    *" debian "*|*" ubuntu "*)
      ;;
    *)
      yellow "检测到系统: ${os_pretty}"
      yellow "当前脚本按 Debian / Ubuntu 适配，请自行确认兼容性。"
      ;;
  esac
}

install_self_script() {
  local binary_path src src_real target_real tmp_script owner

  mkdir -p "$(dirname "$INSTALL_SCRIPT")"

  if [[ "${VXR_BINARY_MODE:-0}" == "1" && -n "${VXR_BINARY_PATH:-}" ]]; then
    binary_path="$(readlink -f -- "$VXR_BINARY_PATH" 2>/dev/null || true)"
    if [[ -n "$binary_path" && -f "$binary_path" && ! -L "$binary_path" && -x "$binary_path" ]]; then
      owner="$(stat -c '%u' "$binary_path" 2>/dev/null || printf 'invalid')"
      if [[ "$owner" == "0" ]]; then
        tmp_script="$(mktemp "$(dirname "$INSTALL_SCRIPT")/.${APP_NAME}.sh.XXXXXX")"
        {
          printf '#!/usr/bin/env bash\n'
          printf 'exec %q "$@"\n' "$binary_path"
        } > "$tmp_script"
        chmod 0755 "$tmp_script"
        mv -Tf -- "$tmp_script" "$INSTALL_SCRIPT"
        return 0
      fi
    fi
  fi

  src="${BASH_SOURCE[0]:-}"
  case "$src" in
    ""|/dev/fd/*|/proc/self/fd/*|/proc/[0-9]*/fd/*)
      src=""
      ;;
  esac

  if [[ -n "$src" && -f "$src" && -r "$src" ]]; then
    src_real="$(readlink -f -- "$src" 2>/dev/null || printf '%s' "$src")"
    target_real="$(readlink -f -- "$INSTALL_SCRIPT" 2>/dev/null || printf '%s' "$INSTALL_SCRIPT")"
    if [[ "$src_real" == "$target_real" ]]; then
      chmod 0755 "$INSTALL_SCRIPT" 2>/dev/null || true
      return 0
    fi
    tmp_script="$(mktemp "$(dirname "$INSTALL_SCRIPT")/.${APP_NAME}.sh.XXXXXX")"
    if install -m 0755 "$src_real" "$tmp_script" 2>/dev/null && mv -Tf -- "$tmp_script" "$INSTALL_SCRIPT"; then
      return 0
    fi
    rm -f -- "$tmp_script"
  fi

  yellow "未能从当前已验证安装包写入维护入口 ${INSTALL_SCRIPT}，Argo 自动刷新将暂不可用。"
  return 1
}

reset_state_globals() {
  DOMAIN=""
  EMAIL=""
  UUID=""
  XHTTP_PATH=""
  SHORT_ID=""
  PRIVATE_KEY=""
  PUBLIC_KEY=""
  VLESS_SERVER_ADDR=""
  CHAIN_SERVER_ADDR=""
  VLESS_SNI=""
  VLESS_FLOW=""
  VLESS_HANDSHAKE_SERVER=""
  VLESS_HANDSHAKE_PORT=""
  TARGET_PORT="$DEFAULT_TARGET_PORT"
  INSTALL_MODE="fake"
  LAST_BACKUP_DIR=""
  MIGRATION_BACKUP_DIR=""
  HY2_ENABLED="0"
  HY2_PORT=""
  HY2_PASSWORD=""
  HY2_OBFS_ENABLED="0"
  HY2_OBFS_PASSWORD=""
  HY2_MASQUERADE_URL=""
  HY2_SERVER_ADDR=""
  HY2_PORT_RANGE=""
  HY2_TLS_SNI=""
  ANYTLS_ENABLED="0"
  ANYTLS_PORT=""
  ANYTLS_PASSWORD=""
  ANYTLS_SERVER_ADDR=""
  ANYTLS_TLS_SNI=""
  SS2022_ENABLED="0"
  SS2022_PORT=""
  SS2022_CIPHER="2022-blake3-aes-128-gcm"
  SS2022_PASSWORD=""
  SS2022_ORIGIN_USER="origin"
  SS2022_ORIGIN_PASSWORD=""
  SS2022_SERVER_ADDR=""
  SUB_ENABLED="0"
  SUB_PORT=""
  SUB_PATH=""
  SUB_SERVICE_USER_CREATED="0"
  SUB_SERVICE_GROUP_CREATED="0"
  ARGO_ENABLED="0"
  ARGO_LOCAL_PORT=""
  ARGO_UUID=""
  ARGO_WS_PATH=""
  ARGO_DOMAIN=""
  ARGO_TUNNEL_MODE="quick"
  ARGO_FIXED_DOMAIN=""
  ARGO_TUNNEL_TOKEN=""
  ARGO_PROTOCOL="http2"
  ARGO_EDGE_IP_VERSION="auto"
  ARGO_EDGE_SERVER=""
  ARGO_EDGE_SNI_MODE="tunnel"
  ARGO_EDGE_SNI=""
  ARGO_SERVICE_USER_CREATED="0"
  ARGO_SERVICE_GROUP_CREATED="0"
  DIRECT_SERVER_ADDR=""
}

safe_load_kv_file() {
  local file="$1" allowlist="$2" owner key val line
  [[ -f "$file" && ! -L "$file" && -r "$file" ]] || return 1
  if [[ "${EUID:-$(id -u)}" -eq 0 ]]; then
    owner="$(stat -c '%u' "$file" 2>/dev/null || printf 'invalid')"
    if [[ "$owner" != "0" ]]; then
      red "拒绝加载非 root 拥有的状态文件: ${file}"
      return 1
    fi
  fi

  if command -v python3 >/dev/null 2>&1; then
    while IFS= read -r -d '' key && IFS= read -r -d '' val; do
      printf -v "$key" '%s' "$val"
    done < <(python3 - "$file" "$allowlist" <<'PY'
import re, shlex, sys

path, allow_raw = sys.argv[1], sys.argv[2]
allowed = set(allow_raw.split())
with open(path, "r", encoding="utf-8", errors="strict") as f:
    for raw_line in f:
        line = raw_line.strip()
        if not line or line.startswith("#"):
            continue
        m = re.match(r"^([A-Z0-9_]+)=(.*)$", line)
        if not m:
            continue
        key, rhs = m.group(1), m.group(2)
        if key not in allowed:
            continue
        if rhs.startswith("$'") and rhs.endswith("'"):
            # Decode ANSI-C $'...' literals produced by bash printf %q safely.
            val = bytes(rhs[2:-1], "utf-8").decode("unicode_escape")
        else:
            # Reject command substitution / unquoted shell metacharacters.
            if "`" in rhs or "$(" in rhs:
                continue
            try:
                parts = shlex.split(rhs, posix=True)
            except ValueError:
                continue
            if len(parts) > 1:
                continue
            val = parts[0] if parts else ""
        sys.stdout.write(key + "\0" + val + "\0")
PY
    )
    return 0
  fi

  # Pure-Bash fallback (supports plain and single/double-quoted simple literals).
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    [[ -z "$line" || "$line" == \#* ]] && continue
    [[ "$line" =~ ^([A-Z0-9_]+)=(.*)$ ]] || continue
    key="${BASH_REMATCH[1]}"
    val="${BASH_REMATCH[2]}"
    [[ " ${allowlist} " == *" ${key} "* ]] || continue
    [[ "$val" != *'$('* && "$val" != *'`'* ]] || continue
    if [[ "$val" == "''" || "$val" == '""' ]]; then
      val=""
    elif [[ "$val" == \'*\' ]]; then
      val="${val#\'}"
      val="${val%\'}"
    elif [[ "$val" == \"*\" ]]; then
      val="${val#\"}"
      val="${val%\"}"
    else
      val="${val//\\/}"
    fi
    printf -v "$key" '%s' "$val"
  done < "$file"
}

STATE_ALLOWED_KEYS="DOMAIN EMAIL UUID XHTTP_PATH SHORT_ID PRIVATE_KEY PUBLIC_KEY VLESS_SERVER_ADDR CHAIN_SERVER_ADDR VLESS_SNI VLESS_FLOW VLESS_HANDSHAKE_SERVER VLESS_HANDSHAKE_PORT TARGET_PORT INSTALL_MODE LAST_BACKUP_DIR MIGRATION_BACKUP_DIR HY2_ENABLED HY2_PORT HY2_PASSWORD HY2_OBFS_ENABLED HY2_OBFS_PASSWORD HY2_MASQUERADE_URL HY2_SERVER_ADDR HY2_PORT_RANGE HY2_TLS_SNI ANYTLS_ENABLED ANYTLS_PORT ANYTLS_PASSWORD ANYTLS_SERVER_ADDR ANYTLS_TLS_SNI SS2022_ENABLED SS2022_PORT SS2022_CIPHER SS2022_PASSWORD SS2022_ORIGIN_USER SS2022_ORIGIN_PASSWORD SS2022_SERVER_ADDR SUB_ENABLED SUB_PORT SUB_PATH SUB_SERVICE_USER_CREATED SUB_SERVICE_GROUP_CREATED ARGO_ENABLED ARGO_LOCAL_PORT ARGO_UUID ARGO_WS_PATH ARGO_DOMAIN ARGO_TUNNEL_MODE ARGO_FIXED_DOMAIN ARGO_TUNNEL_TOKEN ARGO_PROTOCOL ARGO_EDGE_IP_VERSION ARGO_EDGE_SERVER ARGO_EDGE_SNI_MODE ARGO_EDGE_SNI ARGO_SERVICE_USER_CREATED ARGO_SERVICE_GROUP_CREATED"

load_state() {
  [[ -f "$STATE_FILE" && ! -L "$STATE_FILE" ]] || return 1
  reset_state_globals
  safe_load_kv_file "$STATE_FILE" "$STATE_ALLOWED_KEYS" || return 1
  if [[ -z "${ARGO_TUNNEL_TOKEN:-}" && -f "$ARGO_TOKEN_FILE" && ! -L "$ARGO_TOKEN_FILE" && -r "$ARGO_TOKEN_FILE" ]]; then
    ARGO_TUNNEL_TOKEN="$(head -n 1 "$ARGO_TOKEN_FILE" 2>/dev/null | tr -d '\r\n' || true)"
  fi
  normalize_loaded_state
}

normalize_loaded_state() {
  [[ "${SUB_SERVICE_USER_CREATED:-0}" == "1" ]] || SUB_SERVICE_USER_CREATED="0"
  [[ "${SUB_SERVICE_GROUP_CREATED:-0}" == "1" ]] || SUB_SERVICE_GROUP_CREATED="0"
  [[ "${ARGO_SERVICE_USER_CREATED:-0}" == "1" ]] || ARGO_SERVICE_USER_CREATED="0"
  [[ "${ARGO_SERVICE_GROUP_CREATED:-0}" == "1" ]] || ARGO_SERVICE_GROUP_CREATED="0"
  normalize_argo_tunnel_state
  normalize_argo_edge_server
  normalize_argo_edge_sni
  [[ -n "${DOMAIN:-}" ]] || return 0

  if [[ "${HY2_ENABLED:-0}" == "1" ]]; then
    [[ -n "${HY2_SERVER_ADDR:-}" ]] || HY2_SERVER_ADDR="$DOMAIN"
    [[ -n "${HY2_TLS_SNI:-}" ]] || HY2_TLS_SNI="$DOMAIN"
  fi

  if [[ "${ANYTLS_ENABLED:-0}" == "1" ]]; then
    [[ -n "${ANYTLS_SERVER_ADDR:-}" ]] || ANYTLS_SERVER_ADDR="$DOMAIN"
    [[ -n "${ANYTLS_TLS_SNI:-}" ]] || ANYTLS_TLS_SNI="$DOMAIN"
  fi

  if [[ "${SS2022_ENABLED:-0}" == "1" ]]; then
    [[ -n "${SS2022_SERVER_ADDR:-}" ]] || SS2022_SERVER_ADDR="$DOMAIN"
  fi
}

normalize_argo_host() {
  printf '%s' "$1" \
    | tr '[:upper:]' '[:lower:]' \
    | sed -E 's#^[[:space:]]+##; s#[[:space:]]+$##; s#^https?://##; s#/.*$##; s#^\[([0-9a-f:]+)\](:[0-9]+)?$#\1#; s#:[0-9]*$##'
}

argo_is_valid_edge_server() {
  local value="${1:-}"
  value="${value#[}"
  value="${value%]}"
  [[ -n "$value" && ${#value} -le 253 ]] || return 1
  [[ "$value" != *[[:space:]]* && "$value" != */* ]] || return 1

  if [[ "$value" == *:* ]]; then
    if command -v python3 >/dev/null 2>&1; then
      python3 -c 'import ipaddress, sys; a=ipaddress.ip_address(sys.argv[1]); sys.exit(0 if a.version==6 else 1)' "$value" 2>/dev/null
      return $?
    fi
    [[ "$value" =~ ^[0-9a-fA-F:]+$ ]]
    return $?
  fi

  if [[ "$value" =~ ^[0-9.]+$ ]]; then
    [[ "$value" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
    local octet
    local -a parts=()
    IFS='.' read -r -a parts <<< "$value"
    [[ ${#parts[@]} -eq 4 ]] || return 1
    for octet in "${parts[@]}"; do
      [[ "$octet" =~ ^(0|[1-9][0-9]{0,2})$ ]] || return 1
      (( 10#$octet <= 255 )) || return 1
    done
    return 0
  fi

  normalize_and_validate_domain "$value" >/dev/null 2>&1
}

normalize_argo_edge_server() {
  local candidate="" file_value=""

  if [[ -n "${VXR_ARGO_EDGE_SERVER:-}" ]]; then
    if argo_is_valid_edge_server "$VXR_ARGO_EDGE_SERVER"; then
      candidate="$VXR_ARGO_EDGE_SERVER"
    else
      yellow "忽略无效的 VXR_ARGO_EDGE_SERVER: ${VXR_ARGO_EDGE_SERVER}"
    fi
  fi

  if [[ -z "$candidate" && -n "${ARGO_EDGE_SERVER:-}" ]]; then
    if argo_is_valid_edge_server "$ARGO_EDGE_SERVER"; then
      candidate="$ARGO_EDGE_SERVER"
    else
      yellow "状态中的 Argo 连接地址无效，已忽略: ${ARGO_EDGE_SERVER}"
    fi
  fi

  if [[ -z "$candidate" && -r "${ARGO_EDGE_SERVER_FILE:-}" && ! -L "${ARGO_EDGE_SERVER_FILE:-}" ]]; then
    file_value="$(head -n 1 "$ARGO_EDGE_SERVER_FILE" 2>/dev/null | tr -d '\r\n' || true)"
    if argo_is_valid_edge_server "$file_value"; then
      candidate="$file_value"
    fi
  fi

  ARGO_EDGE_SERVER="${candidate:-$ARGO_EDGE_SERVER_DEFAULT}"
}

normalize_argo_edge_sni() {
  ARGO_EDGE_SNI="$(normalize_argo_host "${ARGO_EDGE_SNI:-}")"
  case "${ARGO_EDGE_SNI_MODE:-tunnel}" in
    fixed)
      # A fixed SNI only makes sense for a Named Tunnel: the certificate on
      # the Cloudflare edge must cover the name the client presents.
      if argo_is_named_tunnel && [[ -n "$ARGO_EDGE_SNI" ]] && chain_is_valid_sni "$ARGO_EDGE_SNI"; then
        ARGO_EDGE_SNI_MODE="fixed"
      else
        ARGO_EDGE_SNI=""
        ARGO_EDGE_SNI_MODE="tunnel"
      fi
      ;;
    *)
      ARGO_EDGE_SNI_MODE="tunnel"
      ARGO_EDGE_SNI=""
      ;;
  esac
}

# SNI / WebSocket Host used by Argo clients.
#
# Quick Tunnel: the Cloudflare edge terminates TLS with the current
# trycloudflare.com hostname, so SNI and Host must be that hostname and never
# the preferred connection address.
# Named Tunnel: the fixed tunnel hostname is used, unless the operator
# explicitly pinned a different SNI via ARGO_EDGE_SNI_MODE=fixed.
argo_client_sni() {
  normalize_argo_edge_sni
  if [[ "$ARGO_EDGE_SNI_MODE" == "fixed" && -n "$ARGO_EDGE_SNI" ]]; then
    printf '%s' "$ARGO_EDGE_SNI"
    return 0
  fi
  if [[ -n "${ARGO_DOMAIN:-}" ]]; then
    printf '%s' "$ARGO_DOMAIN"
    return 0
  fi
  return 1
}

normalize_argo_tunnel_state() {
  case "${ARGO_TUNNEL_MODE:-quick}" in
    named|fixed) ARGO_TUNNEL_MODE="named" ;;
    *) ARGO_TUNNEL_MODE="quick" ;;
  esac

  if [[ "$ARGO_TUNNEL_MODE" == "named" ]]; then
    ARGO_FIXED_DOMAIN="$(normalize_argo_host "${ARGO_FIXED_DOMAIN:-${ARGO_DOMAIN:-}}")"
    if [[ -n "$ARGO_FIXED_DOMAIN" ]]; then
      ARGO_DOMAIN="$ARGO_FIXED_DOMAIN"
    fi
  else
    ARGO_FIXED_DOMAIN=""
    ARGO_TUNNEL_TOKEN=""
  fi
}

argo_is_named_tunnel() {
  [[ "${ARGO_TUNNEL_MODE:-quick}" == "named" && -n "${ARGO_FIXED_DOMAIN:-}" && -n "${ARGO_TUNNEL_TOKEN:-}" ]]
}

has_vless_install() {
  [[ -n "${UUID:-}" && -n "${PUBLIC_KEY:-}" && -f "$SING_BOX_CFG" ]]
}

vless_uses_local_nginx() {
  has_vless_install && [[ -z "${VLESS_HANDSHAKE_SERVER:-}" || "${VLESS_HANDSHAKE_SERVER}" == "127.0.0.1" || "${VLESS_HANDSHAKE_SERVER}" == "::1" ]]
}

has_hy2_install() {
  [[ "${HY2_ENABLED:-0}" == "1" && -n "${HY2_PASSWORD:-}" && -f "$SING_BOX_CFG" ]]
}

has_anytls_install() {
  [[ "${ANYTLS_ENABLED:-0}" == "1" && -n "${ANYTLS_PASSWORD:-}" && -f "$SING_BOX_CFG" ]]
}

has_ss2022_install() {
  [[ "${SS2022_ENABLED:-0}" == "1" && -n "${SS2022_PASSWORD:-}" && -f "$SING_BOX_CFG" ]]
}

has_subscription_service() {
  [[ "${SUB_ENABLED:-0}" == "1" && -n "${SUB_PORT:-}" && -n "${SUB_PATH:-}" ]]
}

has_argo_install() {
  [[ "${ARGO_ENABLED:-0}" == "1" && -n "${ARGO_UUID:-}" && -n "${ARGO_WS_PATH:-}" && -n "${ARGO_LOCAL_PORT:-}" ]]
}

chain_profiles_json() {
  if [[ -s "${CHAIN_PROFILES_FILE}" ]] && jq -e 'type == "array"' "${CHAIN_PROFILES_FILE}" >/dev/null 2>&1; then
    cat "${CHAIN_PROFILES_FILE}"
  else
    printf '[]\n'
  fi
}

has_chain_vless_install() {
  [[ -s "${CHAIN_PROFILES_FILE}" ]] && jq -e 'type == "array" and length > 0' "${CHAIN_PROFILES_FILE}" >/dev/null 2>&1
}

chain_profile_count() {
  chain_profiles_json | jq 'length'
}

chain_resolve_server_addr() {
  local server_addr="${CHAIN_SERVER_ADDR:-${VLESS_SERVER_ADDR:-}}"
  if [[ -z "$server_addr" ]]; then
    server_addr="$(detect_public_ipv4 || true)"
  fi
  [[ -n "$server_addr" ]] || return 1
  CHAIN_SERVER_ADDR="$server_addr"
  printf '%s\n' "$server_addr"
}

chain_prepare_server_addr() {
  local server_addr="" answer=""

  server_addr="$(chain_resolve_server_addr || true)"
  if [[ -n "$server_addr" ]]; then
    CHAIN_SERVER_ADDR="$server_addr"
    CHAIN_SERVER_ADDR_VALUE="$server_addr"
    return 0
  fi

  yellow "无法自动检测中转机公网 IPv4。"
  read -r -p "请输入中转机对外使用的 IPv4 / IPv6 / 域名（回车取消）: " answer || return 1
  [[ -n "$answer" ]] || {
    red "未提供连接地址，已取消。"
    return 1
  }
  chain_is_valid_host "$answer" || {
    red "连接地址格式无效: $answer"
    return 1
  }
  CHAIN_SERVER_ADDR="$answer"
  CHAIN_SERVER_ADDR_VALUE="$answer"
}

chain_profile_vless_uri() {
  local profile="$1"
  local server_addr="$2"
  local port uuid sni public_key short_id label uri_host

  port="$(jq -r '.listen_port' <<<"$profile")"
  uuid="$(jq -r '.uuid' <<<"$profile")"
  sni="$(jq -r '.sni' <<<"$profile")"
  public_key="$(jq -r '.public_key' <<<"$profile")"
  short_id="$(jq -r '.short_id' <<<"$profile")"
  uri_host="$(format_uri_host "$server_addr")"
  label="vless-reality-vision-chain-$port"
  printf 'vless://%s@%s:%s?encryption=none&flow=xtls-rprx-vision&security=reality&sni=%s&fp=chrome&pbk=%s&sid=%s&spx=%%2F&type=tcp#%s\n' \
    "$uuid" "$uri_host" "$port" "$(urlenc "$sni")" \
    "$(urlenc "$public_key")" "$(urlenc "$short_id")" "$(urlenc "$label")"
}

chain_ensure_dependencies() {
  require_root
  if command -v jq >/dev/null 2>&1 \
    && command -v openssl >/dev/null 2>&1 \
    && command -v curl >/dev/null 2>&1 \
    && command -v ss >/dev/null 2>&1; then
    return 0
  fi
  pkg_manager_is_apt || {
    red "缺少链式代理依赖（jq / openssl / curl / iproute2），且当前系统不是 Debian / Ubuntu（apt 系）。"
    return 1
  }
  yellow "检测到链式代理依赖不完整，正在自动安装 jq / openssl / curl / iproute2..."
  pkg_prepare_host && pkg_refresh && pkg_install jq openssl curl ca-certificates iproute2
}

chain_inbound_tag() {
  printf 'vless-chain-%s-in' "$1"
}

chain_outbound_tag() {
  printf 'vless-chain-%s-out' "$1"
}

chain_is_valid_port() {
  [[ "$1" =~ ^[0-9]+$ ]] && (( 1 <= 10#$1 && 10#$1 <= 65535 ))
}

chain_normalize_port() {
  chain_is_valid_port "$1" || return 1
  printf '%d\n' "$((10#$1))"
}

chain_is_valid_host() {
  local value="${1:-}"
  value="${value#[}"
  value="${value%]}"
  [[ -n "$value" && ${#value} -le 253 && "$value" != *[[:space:]]* ]] || return 1
  argo_is_valid_edge_server "$value"
}

chain_is_valid_sni() {
  normalize_and_validate_domain "${1:-}" >/dev/null 2>&1
}

chain_is_valid_secret() {
  [[ -n "$1" && "$1" != *[$'\r\n\t']* && "$1" != *[[:cntrl:]]* ]]
}

chain_random_sni() {
  local -a choices=()
  if [[ -n "${REALITY_SNI_CANDIDATES:-}" ]]; then
    IFS=' ' read -r -a choices <<< "${REALITY_SNI_CANDIDATES}"
  fi
  if [[ "${#choices[@]}" -eq 0 ]]; then
    choices=("www.amd.com" "itunes.apple.com" "www.nvidia.com" "www.ti.com" "www.omron.com")
  fi
  printf '%s\n' "${choices[$((RANDOM % ${#choices[@]}))]}"
}

# Concurrently scan REALITY SNI candidates for real TLS 1.3 + HTTP/2 (h2)
# support and rank them by post-DNS TCP+TLS handshake RTT (milliseconds).
# Prints "<ms>\t<host>\t<cipher>" lines sorted fastest-first.
scan_reality_sni_candidates() {
  local limit="${1:-10}" timeout_sec="${2:-3.0}"
  shift 2 2>/dev/null || true
  local -a candidates=()
  if (( $# > 0 )); then
    candidates=("$@")
  else
    IFS=' ' read -r -a candidates <<< "${REALITY_SNI_CANDIDATES:-$REALITY_SNI_DEFAULT}"
  fi
  [[ "${#candidates[@]}" -gt 0 ]] || return 1
  command -v python3 >/dev/null 2>&1 || return 1

  python3 - "$limit" "$timeout_sec" "${candidates[@]}" <<'PY'
import concurrent.futures
import socket
import ssl
import sys
import time

try:
    limit = max(1, int(sys.argv[1]))
    timeout = max(0.5, min(float(sys.argv[2]), 10.0))
except (IndexError, ValueError):
    sys.exit(2)

seen = set()
hosts = []
for raw in sys.argv[3:]:
    h = raw.strip().lower()
    if h and h not in seen:
        seen.add(h)
        hosts.append(h)

if not hosts:
    sys.exit(1)


def make_ctx():
    ctx = ssl.create_default_context()
    ctx.minimum_version = ssl.TLSVersion.TLSv1_3
    ctx.set_alpn_protocols(["h2", "http/1.1"])
    return ctx


def handshake_once(host, addr_info=None):
    ctx = make_ctx()
    sock = None
    try:
        if addr_info is None:
            infos = socket.getaddrinfo(host, 443, type=socket.SOCK_STREAM)
            if not infos:
                return None
            # Prefer IPv4 first when dual-stack so local VPS routing is consistent.
            infos.sort(key=lambda item: 0 if item[0] == socket.AF_INET else 1)
            addr_info = infos[0]
        family, socktype, proto, _, sockaddr = addr_info
        t0 = time.monotonic()
        sock = socket.socket(family, socktype, proto)
        sock.settimeout(timeout)
        sock.connect(sockaddr)
        with ctx.wrap_socket(sock, server_hostname=host) as ssock:
            ms = max(1, int((time.monotonic() - t0) * 1000 + 0.5))
            ver = ssock.version()
            alpn = ssock.selected_alpn_protocol()
            cipher_info = ssock.cipher()
            cipher = cipher_info[0] if cipher_info else ""
            if ver != "TLSv1.3" or alpn != "h2":
                return None
            return (ms, host, cipher, addr_info)
    except OSError:
        return None
    finally:
        if sock is not None:
            try:
                sock.close()
            except OSError:
                pass


def pass1(host):
    return handshake_once(host, None)


def pass2(entry):
    first_ms, host, cipher, addr_info = entry
    best_ms = first_ms
    best_cipher = cipher
    for _ in range(2):
        res = handshake_once(host, addr_info)
        if res is not None and res[0] < best_ms:
            best_ms = res[0]
            best_cipher = res[2]
    return (best_ms, host, best_cipher)


workers = min(16, len(hosts))
with concurrent.futures.ThreadPoolExecutor(max_workers=workers) as ex:
    first_results = [r for r in ex.map(pass1, hosts) if r is not None]

if not first_results:
    sys.exit(1)

first_results.sort(key=lambda item: (item[0], item[1]))
shortlist = first_results[: max(limit, 10)]

with concurrent.futures.ThreadPoolExecutor(max_workers=min(8, len(shortlist))) as ex:
    final_results = list(ex.map(pass2, shortlist))

final_results.sort(key=lambda item: (item[0], item[1]))
for ms, host, cipher in final_results[:limit]:
    print(f"{ms}\t{host}\t{cipher}")
PY
}

probe_single_reality_sni() {
  local host="${1:-}"
  [[ -n "$host" ]] || return 1
  scan_reality_sni_candidates 1 4.0 "$host"
}

pick_best_reality_sni() {
  local line="" ms="" host=""
  if line="$(scan_reality_sni_candidates 1 3.0 2>/dev/null | head -n 1)" && [[ -n "$line" ]]; then
    IFS=$'\t' read -r ms host _ <<< "$line"
    if [[ -n "$host" ]]; then
      printf '%s\n' "$host"
      return 0
    fi
  fi
  printf '%s\n' "$REALITY_SNI_DEFAULT"
  return 1
}

show_reality_sni_scan() {
  local scanned="" idx=0 ms="" host="" cipher=""
  cyan "正在并发扫描 REALITY 候选域名（严格验证 TLS 1.3 + HTTP/2，过滤不可达域名）..."
  if ! scanned="$(scan_reality_sni_candidates 15 3.0)"; then
    red "扫描失败：请检查 VPS 外网连通性或 Python3 环境。"
    return 1
  fi
  echo
  printf '%-4s %-28s %-10s %s\n' "排名" "SNI 域名" "TLS1.3延时" "加密套件"
  printf '%s\n' "----------------------------------------------------------------------"
  while IFS=$'\t' read -r ms host cipher; do
    [[ -n "$host" ]] || continue
    idx=$((idx + 1))
    printf '%-4s %-28s %-10s %s\n' "#${idx}" "$host" "${ms} ms" "${cipher:-TLSv1.3/h2}"
  done <<< "$scanned"
}

prompt_reality_sni_choice() {
  local mode_choice="" scanned="" ms="" host="" cipher="" idx=0 pick="" custom="" ans="" probe_line=""
  local -a ranked_hosts=() ranked_ms=()
  SELECTED_REALITY_SNI="$REALITY_SNI_DEFAULT"

  echo
  echo "请选择 REALITY 伪装域名（SNI）："
  echo "  1) 自动扫描测速优选（检测 TLS 1.3 + H2，从大陆可访含冷门域名池自动选最低延迟）[默认]"
  echo "  2) 自动扫描并展示前 10 个最低延迟域名供手动挑选"
  echo "  3) 手动输入自定义 SNI 域名（默认 ${REALITY_SNI_DEFAULT}）"
  read -r -p "请选择 [1-3，默认 1]: " mode_choice || return 1
  mode_choice="${mode_choice:-1}"

  case "$mode_choice" in
    1|2)
      yellow "正在并发扫描 REALITY 伪装域名（严格检测 TLS 1.3 + H2，预计 2~4 秒）..."
      if scanned="$(scan_reality_sni_candidates 10 3.0)"; then
        while IFS=$'\t' read -r ms host cipher; do
          [[ -n "$host" ]] || continue
          ranked_hosts+=("$host")
          ranked_ms+=("$ms")
        done <<< "$scanned"
      fi

      if [[ "${#ranked_hosts[@]}" -eq 0 ]]; then
        yellow "自动扫描未获得可用结果，已回退默认 SNI：${REALITY_SNI_DEFAULT}"
        SELECTED_REALITY_SNI="$REALITY_SNI_DEFAULT"
        return 0
      fi

      if [[ "$mode_choice" == "1" ]]; then
        local show_n="${#ranked_hosts[@]}"
        (( show_n > 5 )) && show_n=5
        echo "测速前 ${show_n} 名（均已通过 TLS 1.3 + H2 校验）："
        for ((idx = 0; idx < show_n; idx++)); do
          printf '  %d) %-28s %s ms\n' "$((idx + 1))" "${ranked_hosts[$idx]}" "${ranked_ms[$idx]}"
        done
        SELECTED_REALITY_SNI="${ranked_hosts[0]}"
        green "已自动选用最低延迟 SNI：${SELECTED_REALITY_SNI}（${ranked_ms[0]} ms）"
        return 0
      fi

      echo "测速前 ${#ranked_hosts[@]} 名（均已通过 TLS 1.3 + H2 校验，含冷门企业站）："
      for ((idx = 0; idx < ${#ranked_hosts[@]}; idx++)); do
        printf '  %2d) %-28s %s ms\n' "$((idx + 1))" "${ranked_hosts[$idx]}" "${ranked_ms[$idx]}"
      done
      read -r -p "请输入编号 [1-${#ranked_hosts[@]}，默认 1]: " pick || return 1
      pick="${pick:-1}"
      if [[ "$pick" =~ ^[0-9]+$ ]] && (( pick >= 1 && pick <= ${#ranked_hosts[@]} )); then
        SELECTED_REALITY_SNI="${ranked_hosts[$((pick - 1))]}"
        green "已选用 SNI：${SELECTED_REALITY_SNI}（${ranked_ms[$((pick - 1))]} ms）"
      else
        yellow "输入无效，已选用第 1 名：${ranked_hosts[0]}"
        SELECTED_REALITY_SNI="${ranked_hosts[0]}"
      fi
      return 0
      ;;
    3)
      read -r -p "请输入自定义 REALITY SNI 域名 [默认 ${REALITY_SNI_DEFAULT}]: " custom || return 1
      custom="${custom:-$REALITY_SNI_DEFAULT}"
      custom="$(normalize_argo_host "$custom")"
      if ! chain_is_valid_sni "$custom"; then
        red "SNI 域名格式无效: ${custom:-<empty>}"
        return 1
      fi
      yellow "正在校验 ${custom} 是否支持 TLS 1.3 + HTTP/2..."
      if probe_line="$(probe_single_reality_sni "$custom" 2>/dev/null)" && [[ -n "$probe_line" ]]; then
        IFS=$'\t' read -r ms host _ <<< "$probe_line"
        green "校验通过：${custom} 支持 TLS 1.3 + H2（握手延迟 ${ms} ms）"
        SELECTED_REALITY_SNI="$custom"
        return 0
      fi
      yellow "警告：${custom} 未通过 TLS 1.3 + H2 实时探测，REALITY 握手可能会失败。"
      read -r -p "仍要强制使用 ${custom}？[y/N]: " ans || return 1
      if [[ "$ans" =~ ^[Yy]$ ]]; then
        SELECTED_REALITY_SNI="$custom"
        return 0
      fi
      return 1
      ;;
    *)
      yellow "无效选项，已回退默认 SNI：${REALITY_SNI_DEFAULT}"
      SELECTED_REALITY_SNI="$REALITY_SNI_DEFAULT"
      return 0
      ;;
  esac
}

chain_random_port() {
  local candidate="" exclude_list="${1:-}"
  local i
  for i in {1..100}; do
    if command -v shuf >/dev/null 2>&1; then
      candidate="$(shuf -i 20000-60000 -n 1)"
    else
      candidate="$((20000 + $(od -An -N2 -tu2 /dev/urandom) % 40001))"
    fi
    if [[ " ${exclude_list} " == *" ${candidate} "* ]]; then continue; fi
    if port_is_assigned_in_state "$candidate"; then continue; fi
    if port_in_use "$candidate"; then continue; fi
    if chain_profiles_json | jq -e --argjson port "$candidate" 'any(.[]; .listen_port == $port)' >/dev/null 2>&1; then
      continue
    fi
    printf '%s\n' "$candidate"
    return 0
  done
  return 1
}

chain_open_firewall_port() {
  local port="$1"
  if command -v ufw >/dev/null 2>&1 && LC_ALL=C ufw status 2>/dev/null | grep -Fq 'Status: active'; then
    ufw allow "${port}/tcp" >/dev/null || return 1
    return 0
  fi
  if command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
    firewall-cmd --permanent --add-port="${port}/tcp" >/dev/null || return 1
    firewall-cmd --reload >/dev/null || return 1
    return 0
  fi
  yellow "未检测到已启用的 UFW / firewalld，请确认云防火墙已放行 TCP ${port}。"
}

chain_close_firewall_port() {
  local port="${1:-}"
  chain_is_valid_port "$port" || return 0
  if command -v ufw >/dev/null 2>&1 && LC_ALL=C ufw status 2>/dev/null | grep -Fq 'Status: active'; then
    ufw delete allow "${port}/tcp" >/dev/null 2>&1 || true
    return 0
  fi
  if command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
    firewall-cmd --permanent --remove-port="${port}/tcp" >/dev/null 2>&1 || true
    firewall-cmd --reload >/dev/null 2>&1 || true
    return 0
  fi
}

chain_save_profiles() {
  local source_file="$1"
  local tmp_file
  jq -e --argjson max "${CHAIN_MAX_PROFILES}" '
    type == "array" and length <= $max and
    ((map(.listen_port) | unique | length) == length) and
    all(.[];
      (.listen_port | type == "number" and . >= 1 and . <= 65535) and
      (.uuid | type == "string" and length > 0) and
      (.private_key | type == "string" and length > 0) and
      (.public_key | type == "string" and length > 0) and
      (.short_id | type == "string" and length > 0) and
      (.sni | type == "string" and length > 0) and
      (.handshake_server | type == "string" and length > 0) and
      (.handshake_port | type == "number" and . >= 1 and . <= 65535) and
      (.flow | type == "string" and length > 0) and
      (.outbound | . == "direct" or . == "socks5") and
      (if .outbound == "socks5" then
        (.socks_server | type == "string" and length > 0) and
        (.socks_port | type == "number" and . >= 1 and . <= 65535)
      else true end)
    )' "$source_file" >/dev/null || {
    red "链式代理配置校验失败，拒绝保存。"
    return 1
  }
  install -d -m 0700 "$CHAIN_DIR"
  tmp_file="$(mktemp "${CHAIN_PROFILES_FILE}.tmp.XXXXXX")"
  if ! jq -S . "$source_file" > "$tmp_file"; then
    rm -f -- "$tmp_file"
    return 1
  fi
  chmod 0600 "$tmp_file"
  mv -f -- "$tmp_file" "$CHAIN_PROFILES_FILE"
}

has_vpngate_install() {
  [[ -x "$VPNGATE_SCRIPT" && ( -s "${VPNGATE_DIR}/state.json" || -s "${VPNGATE_LEGACY_DIR}/state.json" ) ]] && \
    [[ -n "$("$VPNGATE_SCRIPT" names 2>/dev/null || true)" ]]
}

has_sing_box_protocol_install() {
  has_vless_install || has_chain_vless_install || has_hy2_install || has_anytls_install || has_ss2022_install || has_argo_install
}

clear_vless_state_for_profile() {
  UUID=""
  XHTTP_PATH=""
  SHORT_ID=""
  PRIVATE_KEY=""
  PUBLIC_KEY=""
  VLESS_SERVER_ADDR=""
  VLESS_SNI=""
  VLESS_FLOW=""
  VLESS_HANDSHAKE_SERVER=""
  VLESS_HANDSHAKE_PORT=""
  rm -f "$CLIENT_JSON" "$SHARE_TXT" "$SUB_RAW_TXT" "$SUB_B64_TXT" "$NODE_QR_PNG"
  cleanup_generated_nginx_files
}

clear_hy2_state_for_profile() {
  clear_hy2_port_hopping_rules
  svc_disable_now "$HY2_SERVICE" >/dev/null 2>&1 || true
  rm -f "$HYSTERIA_CFG" "$HY2_CERT_FILE" "$HY2_KEY_FILE"
  rmdir /etc/hysteria >/dev/null 2>&1 || true
  rm -f "$HY2_CLIENT_YAML" "$HY2_CLIENT_OFFICIAL_YAML" "$HY2_CLIENT_SINGBOX_JSON" "$HY2_SHARE_TXT" "$HY2_SUB_RAW_TXT" "$HY2_SUB_NOHOP_RAW_TXT" "$HY2_SUB_B64_TXT" "$HY2_QR_PNG"
  HY2_ENABLED="0"
  HY2_PORT=""
  HY2_PORT_RANGE=""
  HY2_PASSWORD=""
  HY2_OBFS_ENABLED="0"
  HY2_OBFS_PASSWORD=""
  HY2_SERVER_ADDR=""
  HY2_TLS_SNI=""
}

clear_anytls_state_for_profile() {
  svc_disable_now "$MIHOMO_ANYTLS_SERVICE" >/dev/null 2>&1 || true
  rm -rf "$MIHOMO_ANYTLS_DIR"
  rm -f "${UNIT_DIR}/${MIHOMO_ANYTLS_SERVICE}" "$ANYTLS_CLIENT_YAML" "$ANYTLS_SHARE_TXT" "$ANYTLS_SUB_RAW_TXT" "$ANYTLS_SUB_B64_TXT" "$ANYTLS_QR_PNG"
  ANYTLS_ENABLED="0"
  ANYTLS_PORT=""
  ANYTLS_PASSWORD=""
  ANYTLS_SERVER_ADDR=""
  ANYTLS_TLS_SNI=""
}

clear_ss2022_state_for_profile() {
  svc_disable_now "$MIHOMO_SS2022_SERVICE" >/dev/null 2>&1 || true
  rm -rf "$MIHOMO_SS2022_DIR"
  rm -f "${UNIT_DIR}/${MIHOMO_SS2022_SERVICE}" "$SS2022_CLIENT_YAML" "$SS2022_SHARE_TXT" "$SS2022_SUB_RAW_TXT" "$SS2022_SUB_B64_TXT" "$SS2022_QR_PNG"
  SS2022_ENABLED="0"
  SS2022_PORT=""
  SS2022_PASSWORD=""
  SS2022_ORIGIN_USER="origin"
  SS2022_ORIGIN_PASSWORD=""
  SS2022_SERVER_ADDR=""
}

clear_argo_state_for_profile() {
  svc_disable_now "$ARGO_REFRESH_PATH" "$ARGO_REFRESH_TIMER" "$ARGO_REFRESH_SERVICE" "$ARGO_SERVICE" >/dev/null 2>&1 || true
  rm -f "${UNIT_DIR}/${ARGO_SERVICE}" "${UNIT_DIR}/${ARGO_REFRESH_SERVICE}" "${UNIT_DIR}/${ARGO_REFRESH_TIMER}" "${UNIT_DIR}/${ARGO_REFRESH_PATH}" \
    "$ARGO_SHARE_TXT" "$ARGO_SUB_RAW_TXT" "$ARGO_SUB_B64_TXT" "$ARGO_QR_PNG" "$ARGO_BOOT_LOG" "$ARGO_TOKEN_FILE"
  rm -rf "$ARGO_STATE_DIR"
  ARGO_ENABLED="0"
  ARGO_LOCAL_PORT=""
  ARGO_UUID=""
  ARGO_WS_PATH=""
  ARGO_DOMAIN=""
  ARGO_TUNNEL_MODE="quick"
  ARGO_FIXED_DOMAIN=""
  ARGO_TUNNEL_TOKEN=""
  ARGO_PROTOCOL="http2"
  ARGO_EDGE_IP_VERSION="auto"
  ARGO_EDGE_SNI_MODE="tunnel"
  ARGO_EDGE_SNI=""
}

apply_install_profile_selection() {
  local removed=0

  if [[ "$INSTALL_WANT_VLESS" != "1" && ( -n "${UUID:-}" || -n "${PUBLIC_KEY:-}" ) ]]; then
    clear_vless_state_for_profile
    removed=1
  fi
  if [[ "$INSTALL_WANT_HY2" != "1" && "${HY2_ENABLED:-0}" == "1" ]]; then
    clear_hy2_state_for_profile
    removed=1
  fi
  if [[ "$INSTALL_WANT_ANYTLS" != "1" && "${ANYTLS_ENABLED:-0}" == "1" ]]; then
    clear_anytls_state_for_profile
    removed=1
  fi
  if [[ "$INSTALL_WANT_SS2022" != "1" && "${SS2022_ENABLED:-0}" == "1" ]]; then
    clear_ss2022_state_for_profile
    removed=1
  fi
  if [[ "$INSTALL_WANT_ARGO" != "1" && "${ARGO_ENABLED:-0}" == "1" ]]; then
    clear_argo_state_for_profile
    removed=1
  fi

  if [[ "$removed" == "1" ]]; then
    svc_daemon_reload >/dev/null 2>&1 || true
    yellow "已按本次选择清理未选协议的旧安装状态。"
  fi
}

state_dir_allow_service_traversal() {
  mkdir -p "$STATE_DIR"
  chown root:root "$STATE_DIR"
  # Service-specific subdirectories and files remain group-restricted.  The
  # execute-only parent permits traversal without exposing directory listings.
  chmod 0711 "$STATE_DIR"
}

apply_state_dir_permissions() {
  mkdir -p "$STATE_DIR"
  if [[ "${SUB_ENABLED:-0}" == "1" ]] || has_socks5_install; then
    state_dir_allow_service_traversal
  else
    chown root:root "$STATE_DIR"
    chmod 0700 "$STATE_DIR"
  fi
}

save_state() {
  local tmp_state persisted_edge_server="${ARGO_EDGE_SERVER:-}"
  normalize_argo_tunnel_state
  normalize_argo_edge_sni
  apply_state_dir_permissions
  if [[ -n "$persisted_edge_server" ]] && ! argo_is_valid_edge_server "$persisted_edge_server"; then
    persisted_edge_server=""
  fi
  tmp_state="$(mktemp "${STATE_FILE}.tmp.XXXXXX")"
  if ! {
    printf 'DOMAIN=%q\n' "$DOMAIN"
    printf 'EMAIL=%q\n' "$EMAIL"
    printf 'UUID=%q\n' "$UUID"
    printf 'XHTTP_PATH=%q\n' "$XHTTP_PATH"
    printf 'SHORT_ID=%q\n' "$SHORT_ID"
    printf 'PRIVATE_KEY=%q\n' "$PRIVATE_KEY"
    printf 'PUBLIC_KEY=%q\n' "$PUBLIC_KEY"
    printf 'VLESS_SERVER_ADDR=%q\n' "$VLESS_SERVER_ADDR"
    printf 'CHAIN_SERVER_ADDR=%q\n' "$CHAIN_SERVER_ADDR"
    printf 'VLESS_SNI=%q\n' "$VLESS_SNI"
    printf 'VLESS_FLOW=%q\n' "$VLESS_FLOW"
    printf 'VLESS_HANDSHAKE_SERVER=%q\n' "$VLESS_HANDSHAKE_SERVER"
    printf 'VLESS_HANDSHAKE_PORT=%q\n' "$VLESS_HANDSHAKE_PORT"
    printf 'TARGET_PORT=%q\n' "$TARGET_PORT"
    printf 'INSTALL_MODE=%q\n' "$INSTALL_MODE"
    printf 'LAST_BACKUP_DIR=%q\n' "$LAST_BACKUP_DIR"
    printf 'MIGRATION_BACKUP_DIR=%q\n' "$MIGRATION_BACKUP_DIR"
    printf 'HY2_ENABLED=%q\n' "$HY2_ENABLED"
    printf 'HY2_PORT=%q\n' "$HY2_PORT"
    printf 'HY2_PASSWORD=%q\n' "$HY2_PASSWORD"
    printf 'HY2_OBFS_ENABLED=%q\n' "$HY2_OBFS_ENABLED"
    printf 'HY2_OBFS_PASSWORD=%q\n' "$HY2_OBFS_PASSWORD"
    printf 'HY2_MASQUERADE_URL=%q\n' "$HY2_MASQUERADE_URL"
    printf 'HY2_SERVER_ADDR=%q\n' "$HY2_SERVER_ADDR"
    printf 'HY2_PORT_RANGE=%q\n' "$HY2_PORT_RANGE"
    printf 'HY2_TLS_SNI=%q\n' "$HY2_TLS_SNI"
    printf 'ANYTLS_ENABLED=%q\n' "$ANYTLS_ENABLED"
    printf 'ANYTLS_PORT=%q\n' "$ANYTLS_PORT"
    printf 'ANYTLS_PASSWORD=%q\n' "$ANYTLS_PASSWORD"
    printf 'ANYTLS_SERVER_ADDR=%q\n' "$ANYTLS_SERVER_ADDR"
    printf 'ANYTLS_TLS_SNI=%q\n' "$ANYTLS_TLS_SNI"
    printf 'SS2022_ENABLED=%q\n' "$SS2022_ENABLED"
    printf 'SS2022_PORT=%q\n' "$SS2022_PORT"
    printf 'SS2022_CIPHER=%q\n' "$SS2022_CIPHER"
    printf 'SS2022_PASSWORD=%q\n' "$SS2022_PASSWORD"
    printf 'SS2022_ORIGIN_USER=%q\n' "$SS2022_ORIGIN_USER"
    printf 'SS2022_ORIGIN_PASSWORD=%q\n' "$SS2022_ORIGIN_PASSWORD"
    printf 'SS2022_SERVER_ADDR=%q\n' "$SS2022_SERVER_ADDR"
    printf 'SUB_ENABLED=%q\n' "$SUB_ENABLED"
    printf 'SUB_PORT=%q\n' "$SUB_PORT"
    printf 'SUB_PATH=%q\n' "$SUB_PATH"
    printf 'SUB_SERVICE_USER_CREATED=%q\n' "$SUB_SERVICE_USER_CREATED"
    printf 'SUB_SERVICE_GROUP_CREATED=%q\n' "$SUB_SERVICE_GROUP_CREATED"
    printf 'ARGO_ENABLED=%q\n' "$ARGO_ENABLED"
    printf 'ARGO_LOCAL_PORT=%q\n' "$ARGO_LOCAL_PORT"
    printf 'ARGO_UUID=%q\n' "$ARGO_UUID"
    printf 'ARGO_WS_PATH=%q\n' "$ARGO_WS_PATH"
    printf 'ARGO_DOMAIN=%q\n' "$ARGO_DOMAIN"
    printf 'ARGO_TUNNEL_MODE=%q\n' "$ARGO_TUNNEL_MODE"
    printf 'ARGO_FIXED_DOMAIN=%q\n' "$ARGO_FIXED_DOMAIN"
    # Keep ARGO_TUNNEL_TOKEN exclusively in 0600 ARGO_TOKEN_FILE, not duplicated in install.env.
    printf 'ARGO_TUNNEL_TOKEN=%q\n' ""
    printf 'ARGO_PROTOCOL=%q\n' "$ARGO_PROTOCOL"
    printf 'ARGO_EDGE_IP_VERSION=%q\n' "$ARGO_EDGE_IP_VERSION"
    printf 'ARGO_EDGE_SERVER=%q\n' "$persisted_edge_server"
    printf 'ARGO_EDGE_SNI_MODE=%q\n' "$ARGO_EDGE_SNI_MODE"
    printf 'ARGO_EDGE_SNI=%q\n' "$ARGO_EDGE_SNI"
    printf 'ARGO_SERVICE_USER_CREATED=%q\n' "$ARGO_SERVICE_USER_CREATED"
    printf 'ARGO_SERVICE_GROUP_CREATED=%q\n' "$ARGO_SERVICE_GROUP_CREATED"
  } > "$tmp_state"; then
    rm -f -- "$tmp_state"
    return 1
  fi
  chmod 0600 "$tmp_state"
  mv -f -- "$tmp_state" "$STATE_FILE"
}

arm_auto_rollback() {
  if [[ -n "$LAST_BACKUP_DIR" && -d "$LAST_BACKUP_DIR" ]]; then
    AUTO_ROLLBACK_DIR="$LAST_BACKUP_DIR"
    AUTO_ROLLBACK_ARMED="1"
  fi
}

disarm_auto_rollback() {
  AUTO_ROLLBACK_ARMED="0"
  AUTO_ROLLBACK_DIR=""
  ROLLBACK_IN_PROGRESS="0"
}

stop_common_services() {
  svc_stop nginx 2>/dev/null || true
  svc_stop apache2 2>/dev/null || true
  svc_stop caddy 2>/dev/null || true
}

declare -a ACME_STOPPED_WEB_SERVICES=()

stop_web_services_for_acme() {
  local service
  ACME_STOPPED_WEB_SERVICES=()
  for service in nginx apache2 caddy; do
    if svc_is_active "$service" 2>/dev/null; then
      ACME_STOPPED_WEB_SERVICES+=("$service")
      if ! svc_stop "$service"; then
        red "停止 ${service} 失败，正在恢复已停止的 Web 服务。"
        restore_web_services_after_acme || true
        return 1
      fi
    fi
  done
}

restore_web_services_after_acme() {
  local service rc=0
  for service in "${ACME_STOPPED_WEB_SERVICES[@]}"; do
    svc_start "$service" || rc=1
  done
  ACME_STOPPED_WEB_SERVICES=()
  return "$rc"
}

stop_all_related() {
  svc_stop "$SING_BOX_SERVICE" 2>/dev/null || true
  svc_stop xray 2>/dev/null || true
  svc_stop "$HY2_SERVICE" 2>/dev/null || true
  svc_stop "$MIHOMO_ANYTLS_SERVICE" 2>/dev/null || true
  svc_stop "$MIHOMO_SS2022_SERVICE" 2>/dev/null || true
  svc_stop "$SUB_SERVICE" 2>/dev/null || true
  svc_stop "$VPNGATE_SERVICE" 2>/dev/null || true
  svc_stop "$VPNGATE_LEGACY_SERVICE" 2>/dev/null || true
  svc_stop "$ARGO_REFRESH_PATH" 2>/dev/null || true
  svc_stop "$ARGO_REFRESH_TIMER" 2>/dev/null || true
  svc_stop "$ARGO_REFRESH_SERVICE" 2>/dev/null || true
  svc_stop "$ARGO_SERVICE" 2>/dev/null || true
  stop_common_services
}

port_in_use() {
  local port="$1"
  command -v ss >/dev/null 2>&1 || return 1
  ss -H -ltn 2>/dev/null | awk -v p="$port" '
    { sub(/^.*:/, "", $4); if ($4 == p) found = 1 }
    END { exit !found }
  '
}

port_in_use_udp() {
  local port="$1"
  command -v ss >/dev/null 2>&1 || return 1
  ss -H -lun 2>/dev/null | awk -v p="$port" '
    { sub(/^.*:/, "", $4); if ($4 == p) found = 1 }
    END { exit !found }
  '
}

port_is_assigned_in_state() {
  local candidate="$1" assigned
  for assigned in "${TARGET_PORT:-}" "${HY2_PORT:-}" "${ANYTLS_PORT:-}" "${SS2022_PORT:-}" "${SUB_PORT:-}" "${ARGO_LOCAL_PORT:-}" "${SOCKS5_PORT:-}" 80 443; do
    [[ -n "$assigned" && "$assigned" == "$candidate" ]] && return 0
  done
  if [[ -n "${HY2_PORT_RANGE:-}" && "$HY2_PORT_RANGE" =~ ^([0-9]+)-([0-9]+)$ ]]; then
    if (( candidate >= BASH_REMATCH[1] && candidate <= BASH_REMATCH[2] )); then
      return 0
    fi
  fi
  return 1
}

udp_range_in_use() {
  local start="$1" end="$2" endpoint port
  command -v ss >/dev/null 2>&1 || return 1
  while IFS= read -r endpoint; do
    port="${endpoint##*:}"
    [[ "$port" =~ ^[0-9]+$ ]] || continue
    if (( port >= start && port <= end )); then
      return 0
    fi
  done < <(ss -H -lun 2>/dev/null | awk '{print $4}')
  return 1
}

show_port_usage() {
  local port="$1"
  command -v ss >/dev/null 2>&1 || return 0
  ss -H -ltnp 2>/dev/null | awk -v p="$port" '{ a=$4; sub(/^.*:/, "", a); if (a == p) print }' || true
}

show_udp_port_usage() {
  local port="$1"
  command -v ss >/dev/null 2>&1 || return 0
  ss -H -lunp 2>/dev/null | awk -v p="$port" '{ a=$4; sub(/^.*:/, "", a); if (a == p) print }' || true
}

port_used_by_nginx() {
  local port="$1"
  show_port_usage "$port" | grep -Eqi 'nginx'
}

port_used_by_common_web_service() {
  local port="$1"
  show_port_usage "$port" | grep -Eqi 'nginx|apache2|httpd|caddy'
}

pick_hy2_port() {
  local candidate i
  for ((i = 0; i < 200; i++)); do
    candidate="$(shuf -i 10000-29999 -n 1)"
    if ! port_is_assigned_in_state "$candidate" && ! port_in_use_udp "$candidate"; then
      HY2_PORT="$candidate"
      return 0
    fi
  done
  red "无法为 Hysteria2 分配空闲 UDP 端口。"
  return 1
}

pick_anytls_port() {
  local candidate i
  for ((i = 0; i < 200; i++)); do
    candidate="$(shuf -i 10000-29999 -n 1)"
    if ! port_is_assigned_in_state "$candidate" && ! port_in_use "$candidate"; then
      ANYTLS_PORT="$candidate"
      return 0
    fi
  done
  red "无法为 AnyTLS 分配空闲 TCP 端口。"
  return 1
}

pick_ss2022_port() {
  local candidate i
  for ((i = 0; i < 200; i++)); do
    candidate="$(shuf -i 10000-29999 -n 1)"
    if ! port_is_assigned_in_state "$candidate" && ! port_in_use "$candidate" && ! port_in_use_udp "$candidate"; then
      SS2022_PORT="$candidate"
      return 0
    fi
  done
  red "无法为 Shadowsocks-2022 分配空闲端口。"
  return 1
}

pick_subscription_port() {
  local candidate i
  for ((i = 0; i < 200; i++)); do
    candidate="$(shuf -i 10000-29999 -n 1)"
    if ! port_is_assigned_in_state "$candidate" && ! port_in_use "$candidate"; then
      SUB_PORT="$candidate"
      return 0
    fi
  done
  red "无法为订阅服务分配空闲 TCP 端口。"
  return 1
}

pick_argo_local_port() {
  local candidate preferred="${1:-}" i

  if [[ -n "$preferred" ]] && chain_is_valid_port "$preferred" && ! port_in_use "$preferred"; then
    ARGO_LOCAL_PORT="$preferred"
    return 0
  fi

  for ((i = 0; i < 200; i++)); do
    candidate="$(shuf -i 10000-29999 -n 1)"
    if ! port_is_assigned_in_state "$candidate" && ! port_in_use "$candidate"; then
      ARGO_LOCAL_PORT="$candidate"
      return 0
    fi
  done
  red "无法为 Argo 本地监听分配空闲 TCP 端口。"
  return 1
}

pick_hy2_port_range() {
  local start end port_candidate i
  for ((i = 0; i < 200; i++)); do
    port_candidate="$(shuf -i 10000-29999 -n 1)"
    start="$(shuf -i 20000-28900 -n 1)"
    end="$((start + 999))"
    if (( port_candidate >= start && port_candidate <= end )); then
      continue
    fi
    if port_is_assigned_in_state "$port_candidate"; then
      continue
    fi
    if ! port_in_use_udp "$port_candidate" && ! udp_range_in_use "$start" "$end"; then
      HY2_PORT="$port_candidate"
      HY2_PORT_RANGE="${start}-${end}"
      return 0
    fi
  done
  red "无法为 Hysteria2 端口跳跃分配空闲 UDP 端口段。"
  return 1
}

clear_hy2_port_hopping_rules() {
  if [[ -x "$HY2_PORTHOP_DEL" ]]; then
    "$HY2_PORTHOP_DEL" >/dev/null 2>&1 || true
  fi
  if [[ -n "${HY2_PORT:-}" && -n "${HY2_PORT_RANGE:-}" ]]; then
    fw_unredirect_udp_range "$HY2_PORT_RANGE" "$HY2_PORT" "$APP_NAME-hy2" || true
  fi
  rm -f "$HY2_PORTHOP_ADD" "$HY2_PORTHOP_DEL"
}

apply_hy2_port_hopping_rules() {
  local tmp_add tmp_del
  if [[ -z "${HY2_PORT:-}" || -z "${HY2_PORT_RANGE:-}" ]]; then
    return 1
  fi
  fw_backend_is_iptables || {
    red "Hysteria2 UDP 端口跳跃需要 iptables，当前主机缺少 iptables。"
    return 1
  }
  install -d -m 0755 "$(dirname "$HY2_PORTHOP_ADD")"
  clear_hy2_port_hopping_rules
  tmp_add="$(mktemp "$(dirname "$HY2_PORTHOP_ADD")/.hy2-add.XXXXXX")"
  tmp_del="$(mktemp "$(dirname "$HY2_PORTHOP_DEL")/.hy2-del.XXXXXX")"
  if ! fw_emit_udp_redirect_helper add "$HY2_PORT_RANGE" "$HY2_PORT" "$APP_NAME-hy2" > "$tmp_add" \
    || ! fw_emit_udp_redirect_helper del "$HY2_PORT_RANGE" "$HY2_PORT" "$APP_NAME-hy2" > "$tmp_del"; then
    rm -f -- "$tmp_add" "$tmp_del"
    return 1
  fi
  chmod 0755 "$tmp_add" "$tmp_del"
  mv -Tf -- "$tmp_add" "$HY2_PORTHOP_ADD"
  mv -Tf -- "$tmp_del" "$HY2_PORTHOP_DEL"
  "$HY2_PORTHOP_ADD"
}


list_active_nginx_files() {
  {
    [[ -f /etc/nginx/nginx.conf ]] && printf '%s\n' /etc/nginx/nginx.conf
    find /etc/nginx/conf.d -maxdepth 2 \( -type f -o -type l \) -name '*.conf' 2>/dev/null | while IFS= read -r f; do
      readlink -f -- "$f" 2>/dev/null || true
    done
    find /etc/nginx/sites-enabled -maxdepth 1 \( -type f -o -type l \) 2>/dev/null | while IFS= read -r f; do
      readlink -f -- "$f" 2>/dev/null || true
    done
  } | awk 'NF && !seen[$0]++'
}

nginx_active_config_has_443() {
  local file
  while IFS= read -r file; do
    [[ -f "$file" ]] || continue
    if sed 's/#.*//' "$file" | grep -Eq '^[[:space:]]*listen[[:space:]].*(^|[^0-9])443([[:space:];]|$)'; then
      return 0
    fi
  done < <(list_active_nginx_files)
  return 1
}

nginx_active_config_mentions_domain() {
  local file escaped_domain="${DOMAIN//./\\.}"
  while IFS= read -r file; do
    [[ -f "$file" ]] || continue
    if sed 's/#.*//' "$file" | grep -Eq "^[[:space:]]*server_name[[:space:]].*(^|[[:space:]])${escaped_domain}([[:space:];]|$)"; then
      return 0
    fi
  done < <(list_active_nginx_files)
  return 1
}

nginx_active_config_has_target_port() {
  local file exclude_self="${1:-0}"
  while IFS= read -r file; do
    [[ -f "$file" ]] || continue
    if [[ "$exclude_self" == "1" && "$file" == "$NGINX_CFG" ]]; then
      continue
    fi
    if sed 's/#.*//' "$file" | grep -Eq "^[[:space:]]*listen[[:space:]].*(^|[^0-9])(127\\.0\\.0\\.1:)?${TARGET_PORT}([[:space:];]|$)"; then
      return 0
    fi
  done < <(list_active_nginx_files)
  return 1
}

determine_install_mode() {
  local saved_mode="${1:-}"

  INSTALL_MODE="fake"

  if [[ "$saved_mode" == "migrate" ]]; then
    INSTALL_MODE="migrate"
  fi

  if port_in_use 443; then
    if port_used_by_nginx 443; then
      INSTALL_MODE="migrate"
    else
      red "检测到 443 被非 nginx 服务占用，当前版本暂不支持自动迁移。"
      show_port_usage 443
      exit 1
    fi
  elif nginx_active_config_has_443; then
    INSTALL_MODE="migrate"
  fi

  if [[ "$INSTALL_MODE" == "migrate" ]]; then
    if nginx_active_config_has_target_port && ! nginx_active_config_has_443; then
      green "检测到 Nginx 已处于 127.0.0.1:${TARGET_PORT} 迁移状态，本次将跳过重复迁移"
    else
      green "检测到现有 Nginx HTTPS 站点，将尝试迁移到 127.0.0.1:${TARGET_PORT}"
    fi
    if ! nginx_active_config_mentions_domain; then
      yellow "未在当前 Nginx 有效配置中明确检测到域名 ${DOMAIN}"
      if [[ "${VXR_ALLOW_UNMATCHED_NGINX_MIGRATION:-0}" != "1" ]]; then
        local confirm_migration=""
        red "自动迁移会修改所有有效的 Nginx 443 server 块。"
        read -r -p "未匹配到当前域名，仍确认迁移？请输入完整域名 ${DOMAIN}: " confirm_migration || true
        if [[ "$confirm_migration" != "$DOMAIN" ]]; then
          red "已取消未匹配域名的 Nginx 迁移。"
          return 1
        fi
      fi
    fi
  else
    green "未检测到现有 Nginx 443 站点，将部署本地伪装站。"
  fi
}

snapshot_service_states() {
  local destination="$1" service active enabled masked
  : > "$destination"
  for service in nginx apache2 caddy "$SING_BOX_SERVICE" xray "$HY2_SERVICE" \
    "$MIHOMO_ANYTLS_SERVICE" "$MIHOMO_SS2022_SERVICE" "$SUB_SERVICE" \
    "$VPNGATE_SERVICE" "$VPNGATE_LEGACY_SERVICE" "$ARGO_SERVICE" \
    "$ARGO_REFRESH_SERVICE" "$ARGO_REFRESH_TIMER" "$ARGO_REFRESH_PATH"; do
    active=0
    enabled=0
    masked=0
    if svc_is_active "$service" 2>/dev/null; then
      active=1
    fi
    if svc_is_enabled "$service" 2>/dev/null; then
      enabled=1
    fi
    if svc_is_masked "$service"; then
      masked=1
    fi
    printf '%q %s %s %s\n' "$service" "$active" "$enabled" "$masked" >> "$destination"
  done
}

restore_service_states() {
  local source="$1" service active enabled masked rc=0
  [[ -f "$source" ]] || return 0
  while read -r service active enabled masked; do
    [[ -n "$service" ]] || continue
    if [[ "$masked" == "1" ]]; then
      svc_unmask "$service" >/dev/null 2>&1 || true
      if [[ "$active" == "1" ]]; then
        svc_start "$service" >/dev/null 2>&1 || rc=1
      else
        svc_stop "$service" >/dev/null 2>&1 || true
      fi
      svc_mask "$service" >/dev/null 2>&1 || rc=1
    else
      svc_unmask "$service" >/dev/null 2>&1 || true
      if [[ "$enabled" == "1" ]]; then
        svc_enable "$service" >/dev/null 2>&1 || rc=1
      else
        svc_disable "$service" >/dev/null 2>&1 || true
      fi
      if [[ "$active" == "1" ]]; then
        svc_start "$service" >/dev/null 2>&1 || rc=1
      else
        svc_stop "$service" >/dev/null 2>&1 || true
      fi
    fi
  done < "$source"
  return "$rc"
}

restore_migration_backup() {
  local backup_dir="$1" service active enabled masked rc=0

  if [[ -z "$backup_dir" || ! -d "$backup_dir" ]]; then
    red "迁移备份目录不存在: ${backup_dir:-<empty>}"
    return 1
  fi

  # A migration uninstall must restore only the web stack that was displaced
  # from port 443. Restoring the complete installation transaction here would
  # also resurrect old proxy units/configuration after their state directory
  # has been removed.
  svc_stop nginx apache2 caddy >/dev/null 2>&1 || true

  rm -rf /etc/nginx "$WEB_ROOT" "$SSL_DIR" /root/.acme.sh
  if [[ -d "$backup_dir/etc/nginx" ]]; then
    mkdir -p /etc
    cp -a "$backup_dir/etc/nginx" /etc/
  fi
  if [[ -d "$backup_dir$WEB_ROOT" ]]; then
    mkdir -p "$(dirname "$WEB_ROOT")"
    cp -a "$backup_dir$WEB_ROOT" "$WEB_ROOT"
  fi
  if [[ -d "$backup_dir$SSL_DIR" ]]; then
    mkdir -p "$(dirname "$SSL_DIR")"
    cp -a "$backup_dir$SSL_DIR" "$SSL_DIR"
  fi
  if [[ -d "$backup_dir/root/.acme.sh" ]]; then
    mkdir -p /root
    cp -a "$backup_dir/root/.acme.sh" /root/
  fi

  svc_daemon_reload >/dev/null 2>&1 || true
  if [[ -d /etc/nginx && -x "$(command -v nginx 2>/dev/null)" ]]; then
    nginx -t || return 1
  fi

  if [[ -f "$backup_dir/.service-state" ]]; then
    while read -r service active enabled masked; do
      case "$service" in
        nginx|apache2|caddy) ;;
        *) continue ;;
      esac
      if [[ "$masked" == "1" ]]; then
        svc_unmask "$service" >/dev/null 2>&1 || true
        if [[ "$active" == "1" ]]; then
          svc_start "$service" >/dev/null 2>&1 || rc=1
        else
          svc_stop "$service" >/dev/null 2>&1 || true
        fi
        svc_mask "$service" >/dev/null 2>&1 || rc=1
        continue
      fi
      svc_unmask "$service" >/dev/null 2>&1 || true
      if [[ "$enabled" == "1" ]]; then
        svc_enable "$service" >/dev/null 2>&1 || rc=1
      else
        svc_disable "$service" >/dev/null 2>&1 || true
      fi
      if [[ "$active" == "1" ]]; then
        svc_start "$service" >/dev/null 2>&1 || rc=1
      else
        svc_stop "$service" >/dev/null 2>&1 || true
      fi
    done < "$backup_dir/.service-state"
  fi

  return "$rc"
}

managed_share_files() {
  # Canonical inventory of every root-owned single file this project writes.
  # Backup, rollback and uninstall all iterate this list, so an artifact can
  # never be added to one code path and silently forgotten in another.
  printf '%s\n' \
    "$CLIENT_JSON" "$SHARE_TXT" "$SUB_RAW_TXT" "$SUB_B64_TXT" "$NODE_QR_PNG" \
    "$COMBO_SUB_RAW_TXT" "$COMBO_SUB_B64_TXT" "$COMBO_QR_PNG" \
    "$CHAIN_SUB_RAW_TXT" "$CHAIN_SUB_B64_TXT" \
    "$HY2_CLIENT_YAML" "$HY2_CLIENT_OFFICIAL_YAML" "$HY2_CLIENT_SINGBOX_JSON" \
    "$HY2_SHARE_TXT" "$HY2_SUB_RAW_TXT" "$HY2_SUB_NOHOP_RAW_TXT" "$HY2_SUB_B64_TXT" "$HY2_QR_PNG" \
    "$ANYTLS_CLIENT_YAML" "$ANYTLS_SHARE_TXT" "$ANYTLS_SUB_RAW_TXT" "$ANYTLS_SUB_B64_TXT" "$ANYTLS_QR_PNG" \
    "$SS2022_CLIENT_YAML" "$SS2022_SHARE_TXT" "$SS2022_SUB_RAW_TXT" "$SS2022_SUB_B64_TXT" "$SS2022_QR_PNG" \
    "$ARGO_SHARE_TXT" "$ARGO_SUB_RAW_TXT" "$ARGO_SUB_B64_TXT" "$ARGO_QR_PNG"
}

managed_transaction_files() {
  # Helper scripts and tokens created mid-transaction: present only if this
  # project installed them, so rollback removes them when they were absent.
  printf '%s\n' "$ARGO_TOKEN_FILE" "$ARGO_EDGE_SERVER_FILE" "$CERT_RELOAD_HOOK" "$HY2_PORTHOP_ADD" "$HY2_PORTHOP_DEL"
}

managed_unit_files() {
  # Unit files this project owns. VPNGATE_* units are managed by the egress
  # pool's own lifecycle and intentionally stay out of this list.
  printf '%s\n' \
    "$SING_BOX_SERVICE" "$MIHOMO_ANYTLS_SERVICE" "$MIHOMO_SS2022_SERVICE" \
    "$SUB_SERVICE" "$ARGO_SERVICE" "$ARGO_REFRESH_SERVICE" "$ARGO_REFRESH_TIMER" "$ARGO_REFRESH_PATH"
}

backup_existing_files() {
  local ts copied=0 transaction_file unit_file share_file
  ts="$(date +%Y%m%d-%H%M%S)"
  install -d -m 0700 "$BACKUP_ROOT"
  LAST_BACKUP_DIR="$(mktemp -d "${BACKUP_ROOT}/${ts}.XXXXXX")"
  chmod 0700 "$LAST_BACKUP_DIR"
  snapshot_service_states "${LAST_BACKUP_DIR}/.service-state"
  {
    if acct_user_exists "$SUB_SERVICE_USER"; then
      echo "user:${SUB_SERVICE_USER}=1"
    else
      echo "user:${SUB_SERVICE_USER}=0"
    fi
    if acct_group_exists "$SUB_SERVICE_GROUP"; then
      echo "group:${SUB_SERVICE_GROUP}=1"
    else
      echo "group:${SUB_SERVICE_GROUP}=0"
    fi
    if acct_user_exists "$ARGO_SERVICE_USER"; then
      echo "user:${ARGO_SERVICE_USER}=1"
    else
      echo "user:${ARGO_SERVICE_USER}=0"
    fi
    if acct_group_exists "$ARGO_SERVICE_GROUP"; then
      echo "group:${ARGO_SERVICE_GROUP}=1"
    else
      echo "group:${ARGO_SERVICE_GROUP}=0"
    fi
  } > "${LAST_BACKUP_DIR}/.user-state"

  if [[ -d /etc/nginx ]]; then
    mkdir -p "$LAST_BACKUP_DIR/etc"
    cp -a /etc/nginx "$LAST_BACKUP_DIR/etc/"
    copied=1
  fi

  if [[ -f "$SING_BOX_CFG" ]]; then
    mkdir -p "$LAST_BACKUP_DIR$(dirname "$SING_BOX_CFG")"
    cp -a "$SING_BOX_CFG" "$LAST_BACKUP_DIR$SING_BOX_CFG"
    copied=1
  fi

  if [[ -f "$XRAY_CFG" ]]; then
    mkdir -p "$LAST_BACKUP_DIR$(dirname "$XRAY_CFG")"
    cp -a "$XRAY_CFG" "$LAST_BACKUP_DIR$XRAY_CFG"
    copied=1
  fi

  if [[ -d "$WEB_ROOT" ]]; then
    mkdir -p "$LAST_BACKUP_DIR$(dirname "$WEB_ROOT")"
    cp -a "$WEB_ROOT" "$LAST_BACKUP_DIR$WEB_ROOT"
    copied=1
  fi

  if [[ -d "$SSL_DIR" ]]; then
    mkdir -p "$LAST_BACKUP_DIR$(dirname "$SSL_DIR")"
    cp -a "$SSL_DIR" "$LAST_BACKUP_DIR$SSL_DIR"
    copied=1
  fi

  if [[ -d /root/.acme.sh ]]; then
    mkdir -p "$LAST_BACKUP_DIR/root"
    cp -a /root/.acme.sh "$LAST_BACKUP_DIR/root/"
    copied=1
  fi

  if [[ -d "$ARGO_STATE_DIR" ]]; then
    mkdir -p "$LAST_BACKUP_DIR$(dirname "$ARGO_STATE_DIR")"
    cp -a "$ARGO_STATE_DIR" "$LAST_BACKUP_DIR$ARGO_STATE_DIR"
    copied=1
  fi

  if [[ -d "$VPNGATE_DIR" ]]; then
    mkdir -p "$LAST_BACKUP_DIR$(dirname "$VPNGATE_DIR")"
    cp -a "$VPNGATE_DIR" "$LAST_BACKUP_DIR$VPNGATE_DIR"
    copied=1
  fi

  if [[ -f "$STATE_FILE" ]]; then
    mkdir -p "$LAST_BACKUP_DIR$(dirname "$STATE_FILE")"
    cp -a "$STATE_FILE" "$LAST_BACKUP_DIR$STATE_FILE"
    copied=1
  fi

  if [[ -d "$CHAIN_DIR" ]]; then
    mkdir -p "$LAST_BACKUP_DIR$(dirname "$CHAIN_DIR")"
    cp -a "$CHAIN_DIR" "$LAST_BACKUP_DIR$CHAIN_DIR"
    copied=1
  fi

  if [[ -d /etc/hysteria ]]; then
    mkdir -p "$LAST_BACKUP_DIR/etc"
    cp -a /etc/hysteria "$LAST_BACKUP_DIR/etc/"
    copied=1
  fi

  if [[ -d "$MIHOMO_ANYTLS_DIR" ]]; then
    mkdir -p "$LAST_BACKUP_DIR$(dirname "$MIHOMO_ANYTLS_DIR")"
    cp -a "$MIHOMO_ANYTLS_DIR" "$LAST_BACKUP_DIR$MIHOMO_ANYTLS_DIR"
    copied=1
  fi

  if [[ -d "$MIHOMO_SS2022_DIR" ]]; then
    mkdir -p "$LAST_BACKUP_DIR$(dirname "$MIHOMO_SS2022_DIR")"
    cp -a "$MIHOMO_SS2022_DIR" "$LAST_BACKUP_DIR$MIHOMO_SS2022_DIR"
    copied=1
  fi

  if [[ -f "${UNIT_DIR}/${SING_BOX_SERVICE}" ]]; then
    mkdir -p "$LAST_BACKUP_DIR${UNIT_DIR}"
    cp -a "${UNIT_DIR}/${SING_BOX_SERVICE}" "$LAST_BACKUP_DIR${UNIT_DIR}/"
    copied=1
  fi

  if [[ -f "$SING_BOX_SERVICE_TUNING" ]]; then
    mkdir -p "$LAST_BACKUP_DIR$(dirname "$SING_BOX_SERVICE_TUNING")"
    cp -a "$SING_BOX_SERVICE_TUNING" "$LAST_BACKUP_DIR$SING_BOX_SERVICE_TUNING"
    copied=1
  fi

  if [[ -f "${UNIT_DIR}/${MIHOMO_ANYTLS_SERVICE}" ]]; then
    mkdir -p "$LAST_BACKUP_DIR${UNIT_DIR}"
    cp -a "${UNIT_DIR}/${MIHOMO_ANYTLS_SERVICE}" "$LAST_BACKUP_DIR${UNIT_DIR}/"
    copied=1
  fi

  if [[ -f "${UNIT_DIR}/${MIHOMO_SS2022_SERVICE}" ]]; then
    mkdir -p "$LAST_BACKUP_DIR${UNIT_DIR}"
    cp -a "${UNIT_DIR}/${MIHOMO_SS2022_SERVICE}" "$LAST_BACKUP_DIR${UNIT_DIR}/"
    copied=1
  fi

  if [[ -d "$SUBSCRIPTION_DIR" ]]; then
    mkdir -p "$LAST_BACKUP_DIR$(dirname "$SUBSCRIPTION_DIR")"
    cp -a "$SUBSCRIPTION_DIR" "$LAST_BACKUP_DIR$SUBSCRIPTION_DIR"
    copied=1
  fi

  if [[ -f "$SUB_SERVER_SCRIPT" ]]; then
    mkdir -p "$LAST_BACKUP_DIR$(dirname "$SUB_SERVER_SCRIPT")"
    cp -a "$SUB_SERVER_SCRIPT" "$LAST_BACKUP_DIR$SUB_SERVER_SCRIPT"
    copied=1
  fi

  if [[ -f "$INSTALL_SCRIPT" ]]; then
    mkdir -p "$LAST_BACKUP_DIR$(dirname "$INSTALL_SCRIPT")"
    cp -a "$INSTALL_SCRIPT" "$LAST_BACKUP_DIR$INSTALL_SCRIPT"
    copied=1
  fi

  while IFS= read -r transaction_file; do
    if [[ -f "$transaction_file" && ! -L "$transaction_file" ]]; then
      mkdir -p "$LAST_BACKUP_DIR$(dirname "$transaction_file")"
      cp -a "$transaction_file" "$LAST_BACKUP_DIR$transaction_file"
      copied=1
    fi
  done < <(managed_transaction_files)

  while IFS= read -r unit_file; do
    if [[ -f "${UNIT_DIR}/${unit_file}" ]]; then
      mkdir -p "$LAST_BACKUP_DIR${UNIT_DIR}"
      cp -a "${UNIT_DIR}/${unit_file}" "$LAST_BACKUP_DIR${UNIT_DIR}/"
      copied=1
    fi
  done < <(managed_unit_files)

  while IFS= read -r share_file; do
    if [[ -f "$share_file" ]]; then
      mkdir -p "$LAST_BACKUP_DIR$(dirname "$share_file")"
      cp -a "$share_file" "$LAST_BACKUP_DIR$share_file"
      copied=1
    fi
  done < <(managed_share_files)

  if [[ $copied -eq 1 ]]; then
    green "已备份现有配置到: $LAST_BACKUP_DIR"
  else
    # Keep an empty transaction snapshot as an explicit "previously absent"
    # baseline. This lets automatic rollback clean files created by a failed
    # first installation instead of being silently disabled.
    printf 'fresh-install\n' > "${LAST_BACKUP_DIR}/.transaction-kind"
    green "已创建全新安装事务快照: $LAST_BACKUP_DIR"
  fi
}

restore_backup_dir() {
  local backup_dir="$1" transaction_file unit_file share_file managed_file managed_unit

  if [[ -z "$backup_dir" || ! -d "$backup_dir" ]]; then
    red "备份目录不存在: ${backup_dir:-<empty>}"
    return 1
  fi

  stop_all_related
  clear_hy2_port_hopping_rules || true

  # Delete every artifact this project owns before restoring. The lists come
  # from the same canonical inventories the backup iterated, so an artifact can
  # no longer be backed up and then skipped here. The previous hand-written
  # list here forgot the single-file VLESS share artifacts (client json, share
  # and subscription text, the node QR image) plus the combo QR and the SOCKS5
  # chain subscription pair, so a rollback left stale files behind.
  rm -f "$NGINX_CFG" "$NGINX_REALIP_CFG" "$SING_BOX_CFG"
  while IFS= read -r managed_file; do
    rm -f "$managed_file"
  done < <(managed_share_files)
  rm -f "$SUB_SERVER_SCRIPT"
  while IFS= read -r managed_file; do
    rm -f "$managed_file"
  done < <(managed_transaction_files)
  while IFS= read -r managed_unit; do
    rm -f "${UNIT_DIR}/${managed_unit}"
  done < <(managed_unit_files)
  rm -rf "$WEB_ROOT" "$SSL_DIR" "$MIHOMO_ANYTLS_DIR" "$MIHOMO_SS2022_DIR" "$SUBSCRIPTION_DIR" "$ARGO_STATE_DIR" "$VPNGATE_DIR"

  if [[ -d "$backup_dir/etc/nginx" ]]; then
    rm -rf /etc/nginx
    mkdir -p /etc
    cp -a "$backup_dir/etc/nginx" /etc/
  else
    # The transaction may have installed the nginx package after taking a
    # fresh-host snapshot. Keep its package-owned defaults so a rollback does
    # not leave dpkg reporting nginx as installed while nginx.conf is missing;
    # project-owned files were removed above.
    rm -f "$NGINX_CFG" "$NGINX_REALIP_CFG"
  fi

  rm -rf /root/.acme.sh
  if [[ -d "$backup_dir/root/.acme.sh" ]]; then
    mkdir -p /root
    cp -a "$backup_dir/root/.acme.sh" /root/
  fi

  if [[ -d "$backup_dir$ARGO_STATE_DIR" ]]; then
    mkdir -p "$(dirname "$ARGO_STATE_DIR")"
    cp -a "$backup_dir$ARGO_STATE_DIR" "$ARGO_STATE_DIR"
  fi

  if [[ -f "$backup_dir$SING_BOX_CFG" ]]; then
    mkdir -p "$(dirname "$SING_BOX_CFG")"
    cp -a "$backup_dir$SING_BOX_CFG" "$SING_BOX_CFG"
  else
    rm -f "$SING_BOX_CFG"
  fi

  if [[ -f "$backup_dir$XRAY_CFG" ]]; then
    mkdir -p "$(dirname "$XRAY_CFG")"
    cp -a "$backup_dir$XRAY_CFG" "$XRAY_CFG"
  else
    rm -f "$XRAY_CFG"
  fi

  if [[ -d "$backup_dir$WEB_ROOT" ]]; then
    mkdir -p "$(dirname "$WEB_ROOT")"
    cp -a "$backup_dir$WEB_ROOT" "$WEB_ROOT"
  fi

  if [[ -d "$backup_dir$SSL_DIR" ]]; then
    mkdir -p "$(dirname "$SSL_DIR")"
    cp -a "$backup_dir$SSL_DIR" "$SSL_DIR"
  fi

  if [[ -f "$backup_dir$STATE_FILE" ]]; then
    mkdir -p "$STATE_DIR"
    cp -a "$backup_dir$STATE_FILE" "$STATE_FILE"
    apply_state_dir_permissions
  else
    rm -f "$STATE_FILE"
    rmdir "$STATE_DIR" 2>/dev/null || true
  fi

  if [[ -d "$backup_dir$CHAIN_DIR" ]]; then
    mkdir -p "$(dirname "$CHAIN_DIR")"
    cp -a "$backup_dir$CHAIN_DIR" "$CHAIN_DIR"
  else
    rm -rf "$CHAIN_DIR"
  fi

  if [[ -d "$backup_dir$VPNGATE_DIR" ]]; then
    mkdir -p "$(dirname "$VPNGATE_DIR")"
    cp -a "$backup_dir$VPNGATE_DIR" "$VPNGATE_DIR"
  fi

  if [[ -d "$backup_dir$SUBSCRIPTION_DIR" ]]; then
    mkdir -p "$(dirname "$SUBSCRIPTION_DIR")"
    cp -a "$backup_dir$SUBSCRIPTION_DIR" "$SUBSCRIPTION_DIR"
  fi

  if [[ -d "$backup_dir/etc/hysteria" ]]; then
    rm -rf /etc/hysteria
    mkdir -p /etc
    cp -a "$backup_dir/etc/hysteria" /etc/
  else
    rm -rf /etc/hysteria
  fi

  if [[ -d "$backup_dir$MIHOMO_ANYTLS_DIR" ]]; then
    mkdir -p "$(dirname "$MIHOMO_ANYTLS_DIR")"
    cp -a "$backup_dir$MIHOMO_ANYTLS_DIR" "$MIHOMO_ANYTLS_DIR"
  fi

  if [[ -d "$backup_dir$MIHOMO_SS2022_DIR" ]]; then
    mkdir -p "$(dirname "$MIHOMO_SS2022_DIR")"
    cp -a "$backup_dir$MIHOMO_SS2022_DIR" "$MIHOMO_SS2022_DIR"
  fi

  if [[ -f "$backup_dir$SING_BOX_SERVICE_TUNING" ]]; then
    mkdir -p "$(dirname "$SING_BOX_SERVICE_TUNING")"
    cp -a "$backup_dir$SING_BOX_SERVICE_TUNING" "$SING_BOX_SERVICE_TUNING"
  else
    rm -f "$SING_BOX_SERVICE_TUNING"
  fi

  if [[ -f "$backup_dir$SUB_SERVER_SCRIPT" ]]; then
    mkdir -p "$(dirname "$SUB_SERVER_SCRIPT")"
    cp -a "$backup_dir$SUB_SERVER_SCRIPT" "$SUB_SERVER_SCRIPT"
  fi

  if [[ -f "$backup_dir$INSTALL_SCRIPT" ]]; then
    mkdir -p "$(dirname "$INSTALL_SCRIPT")"
    cp -a "$backup_dir$INSTALL_SCRIPT" "$INSTALL_SCRIPT"
  fi

  while IFS= read -r transaction_file; do
    if [[ -f "$backup_dir$transaction_file" ]]; then
      mkdir -p "$(dirname "$transaction_file")"
      cp -a "$backup_dir$transaction_file" "$transaction_file"
    else
      rm -f "$transaction_file"
    fi
  done < <(managed_transaction_files)

  while IFS= read -r unit_file; do
    if [[ -f "$backup_dir${UNIT_DIR}/${unit_file}" ]]; then
      mkdir -p "${UNIT_DIR}"
      cp -a "$backup_dir${UNIT_DIR}/${unit_file}" "${UNIT_DIR}/${unit_file}"
    else
      rm -f "${UNIT_DIR}/${unit_file}"
    fi
  done < <(managed_unit_files)

  while IFS= read -r share_file; do
    if [[ -f "$backup_dir$share_file" ]]; then
      mkdir -p "$(dirname "$share_file")"
      cp -a "$backup_dir$share_file" "$share_file"
    else
      rm -f "$share_file"
    fi
  done < <(managed_share_files)

  svc_daemon_reload >/dev/null 2>&1 || true

  local restore_validate_rc=0
  if [[ -d /etc/nginx && -x "$(command -v nginx 2>/dev/null)" ]]; then
    nginx -t || { yellow "回滚后 nginx -t 校验未通过，继续恢复其他服务与账户状态。"; restore_validate_rc=1; }
  fi

  if [[ -f "$SING_BOX_CFG" && -x "$SING_BOX_BIN" ]]; then
    "$SING_BOX_BIN" check -c "$SING_BOX_CFG" || { yellow "回滚后 sing-box check 校验未通过，继续恢复其他服务与账户状态。"; restore_validate_rc=1; }
  fi

  restore_service_states "${backup_dir}/.service-state" || restore_validate_rc=1

  if [[ -f "${backup_dir}/.user-state" ]]; then
    if grep -Fqx "user:${SUB_SERVICE_USER}=0" "${backup_dir}/.user-state" \
      || grep -Fqx "${SUB_SERVICE_USER}=0" "${backup_dir}/.user-state"; then
      acct_delete_user "$SUB_SERVICE_USER"
    fi
    if grep -Fqx "group:${SUB_SERVICE_GROUP}=0" "${backup_dir}/.user-state"; then
      acct_delete_group "$SUB_SERVICE_GROUP"
    fi
    if grep -Fqx "user:${ARGO_SERVICE_USER}=0" "${backup_dir}/.user-state" \
      || grep -Fqx "${ARGO_SERVICE_USER}=0" "${backup_dir}/.user-state"; then
      acct_delete_user "$ARGO_SERVICE_USER"
    fi
    if grep -Fqx "group:${ARGO_SERVICE_GROUP}=0" "${backup_dir}/.user-state"; then
      acct_delete_group "$ARGO_SERVICE_GROUP"
    fi
  fi

  if [[ -x "$HY2_PORTHOP_ADD" ]]; then
    "$HY2_PORTHOP_ADD" >/dev/null 2>&1 || true
  fi

  if (( restore_validate_rc == 0 )); then
    green "已恢复备份: $backup_dir"
  else
    yellow "已恢复备份文件与服务，但存在配置校验告警: $backup_dir"
    return 1
  fi
}

restore_latest_backup() {
  local backup_dir=""

  require_root

  if load_state && [[ -n "${LAST_BACKUP_DIR:-}" && -d "${LAST_BACKUP_DIR:-}" ]]; then
    backup_dir="$LAST_BACKUP_DIR"
  elif [[ -d "$BACKUP_ROOT" ]]; then
    backup_dir="$(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d | sort | tail -n 1)"
  fi

  if [[ -z "$backup_dir" ]]; then
    red "未找到可恢复的备份"
    return 1
  fi

  yellow "将恢复最近备份: $backup_dir"
  read -r -p "确认恢复？[y/N]: " ans
  [[ "$ans" =~ ^[Yy]$ ]] || return 0

  restore_backup_dir "$backup_dir"
}

check_ports_before_install() {
  if port_in_use 443; then
    red "443 端口仍被占用，无法继续。"
    show_port_usage 443
    exit 1
  fi

  if port_in_use 80 && ! port_used_by_common_web_service 80; then
    red "80 端口仍被未知服务占用，无法签发证书。"
    show_port_usage 80
    exit 1
  fi

  if port_in_use 80; then
    red "80 端口仍被占用，无法签发证书。"
    show_port_usage 80
    exit 1
  fi

  if port_in_use "$TARGET_PORT"; then
    red "${TARGET_PORT} 端口仍被占用，无法部署本地目标站。"
    show_port_usage "$TARGET_PORT"
    exit 1
  fi
}

disable_apt_sources_without_release() {
  local log_file="$1"

  command -v python3 >/dev/null 2>&1 || return 1
  python3 - "$log_file" <<'PY'
import pathlib
import re
import shutil
import sys
import time

log_path = pathlib.Path(sys.argv[1])
try:
    log = log_path.read_text(encoding="utf-8", errors="ignore")
except OSError:
    sys.exit(1)

pairs = []
for match in re.finditer(r"The repository '([^']+) Release' does not have a Release file", log):
    parts = match.group(1).split()
    if len(parts) >= 2:
        pairs.append((parts[0], parts[1]))

if not pairs:
    sys.exit(1)

sources = [pathlib.Path("/etc/apt/sources.list")]
sources_dir = pathlib.Path("/etc/apt/sources.list.d")
if sources_dir.is_dir():
    sources.extend(sorted(sources_dir.glob("*.list")))
    sources.extend(sorted(sources_dir.glob("*.sources")))

stamp = time.strftime("%Y%m%d%H%M%S")
changed = []

def line_matches(line: str, uri: str, suite: str) -> bool:
    stripped = line.strip()
    if not stripped or stripped.startswith("#"):
        return False
    if not stripped.startswith(("deb ", "deb-src ")):
        return False
    return uri in stripped and re.search(r"(^|[ \t])" + re.escape(suite) + r"([ \t]|$)", stripped) is not None

for path in sources:
    if not path.exists() or not path.is_file():
        continue
    try:
        text = path.read_text(encoding="utf-8", errors="ignore")
    except OSError:
        continue

    if path.suffix == ".sources":
        stanzas = re.split(r"(\n[ \t]*\n+)", text)
        out_stanzas = []
        file_changed = False
        for part in stanzas:
            if not part.strip():
                out_stanzas.append(part)
                continue
            matched = False
            for uri, suite in pairs:
                if uri.rstrip("/") in part and re.search(r"^Suites:\s+.*(?:^|[ \t])" + re.escape(suite) + r"(?:[ \t]|$)", part, re.M):
                    matched = True
                    break
            if matched and not re.search(r"^Enabled:\s*no\b", part, re.M):
                if re.search(r"^Enabled:\s*", part, re.M):
                    part = re.sub(r"^Enabled:.*$", "Enabled: no", part, flags=re.M)
                else:
                    part = part.rstrip("\n") + "\nEnabled: no\n"
                file_changed = True
            out_stanzas.append(part)
        if file_changed:
            backup_dir = pathlib.Path("/root/vless-xhttp-reality-self-backup/apt-disabled")
            try:
                backup_dir.mkdir(parents=True, exist_ok=True)
                shutil.copy2(path, backup_dir / f"{path.name}.bak-{stamp}")
                tmp_path = path.with_name(f".{path.name}.tmp-{stamp}")
                tmp_path.write_text("".join(out_stanzas), encoding="utf-8")
                tmp_path.replace(path)
                changed.append(f"{path} (disabled broken stanza)")
            except OSError:
                pass
        continue

    lines = text.splitlines(True)
    out = []
    file_changed = False
    for line in lines:
        if any(line_matches(line, uri, suite) for uri, suite in pairs):
            out.append("# disabled by vless-xhttp-reality-self: apt source has no Release file\n")
            out.append("# " + line)
            file_changed = True
        else:
            out.append(line)
    if file_changed:
        backup_dir = pathlib.Path("/root/vless-xhttp-reality-self-backup/apt-disabled")
        try:
            backup_dir.mkdir(parents=True, exist_ok=True)
            shutil.copy2(path, backup_dir / f"{path.name}.bak-{stamp}")
            tmp_path = path.with_name(f".{path.name}.tmp-{stamp}")
            tmp_path.write_text("".join(out), encoding="utf-8")
            tmp_path.replace(path)
            changed.append(f"{path}")
        except OSError:
            pass

for item in changed:
    print(item)
sys.exit(0 if changed else 1)
PY
}

apt_get_update_resilient() {
  local log_file disabled_sources

  log_file="$(mktemp)"
  if LC_ALL=C LANG=C apt_get update 2>&1 | tee "$log_file"; then
    rm -f "$log_file"
    return 0
  fi

  disabled_sources="$(disable_apt_sources_without_release "$log_file" || true)"
  if [[ -z "$disabled_sources" ]]; then
    rm -f "$log_file"
    return 100
  fi

  yellow "APT 源存在无 Release 文件的坏源，已禁用故障源后重试："
  printf '%s\n' "$disabled_sources" | sed 's/^/  - /'
  rm -f "$log_file"
  LC_ALL=C LANG=C apt_get update
}

ensure_standard_tmp_permissions() {
  local owner mode

  [[ -d /tmp && ! -L /tmp ]] || {
    red "/tmp 必须是实际目录，拒绝在符号链接或非目录路径上运行 APT。"
    return 1
  }
  owner="$(stat -c '%u' /tmp 2>/dev/null || true)"
  [[ "$owner" == "0" ]] || {
    red "/tmp 必须由 root 拥有，当前 UID: ${owner:-unknown}"
    return 1
  }
  mode="$(stat -c '%a' /tmp 2>/dev/null || true)"
  if [[ "$mode" != "1777" ]]; then
    yellow "检测到 /tmp 权限为 ${mode:-unknown}，修复为 Debian/Ubuntu 标准的 1777。"
    chmod 1777 /tmp
  fi
}

install_packages() {
  pkg_prepare_host
  pkg_refresh
  pkg_install curl wget socat openssl nginx jq ca-certificates python3 qrencode iproute2 iptables nftables gzip cron kmod procps gnupg lsb-release || \
    pkg_install curl wget socat openssl nginx jq ca-certificates python3 qrencode iproute2 iptables nftables gzip kmod procps gnupg lsb-release
  if [[ "$(detect_init_system)" != "unknown" ]]; then
    svc_enable_now cron >/dev/null 2>&1 || svc_enable_now crond >/dev/null 2>&1 || true
  fi
}

install_vpngate_deps() {
  pkg_prepare_host
  pkg_refresh
  pkg_install openvpn iproute2 python3 ca-certificates curl jq procps || \
    pkg_install openvpn iproute python3 ca-certificates curl jq procps
}

install_vpngate_manager_script() {
  local arch repo release_version src src_bin script_dir url checksum_url asset
  local tmp_dir expected

  script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
  src_bin="${script_dir}/${APP_NAME}-egress-pool"
  # A bundled helper belongs to the same verified release and must replace an
  # older installed helper before the early-return compatibility path.
  if [[ -x "$src_bin" ]]; then
    install -m 0755 "$src_bin" "$VPNGATE_SCRIPT"
    return 0
  fi

  src="${script_dir}/vpngate_top20.py"
  if [[ -r "$src" ]]; then
    install -m 0755 "$src" "$VPNGATE_SCRIPT"
    return 0
  fi

  if [[ -x "$VPNGATE_SCRIPT" ]] && "$VPNGATE_SCRIPT" front-protocol >/dev/null 2>&1; then
    return 0
  fi

  case "$(uname -m)" in
    x86_64|amd64) arch="amd64" ;;
    aarch64|arm64) arch="arm64" ;;
    armv7l|armv7) arch="armv7" ;;
    *) red "智能出口池暂不支持当前 CPU 架构: $(uname -m)"; return 1 ;;
  esac
  repo="${RELEASE_REPO:-tao-t356/vless-xhttp-reality-self}"
  if [[ ! "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; then
    yellow "忽略非法 Release 仓库名: ${repo}"
    repo="tao-t356/vless-xhttp-reality-self"
  fi
  release_version="${VXR_RELEASE_VERSION:-${RELEASE_VERSION:-latest}}"
  if [[ "$release_version" != "latest" && ! "$release_version" =~ ^[A-Za-z0-9._-]+$ ]]; then
    yellow "忽略非法 Release 版本: ${release_version}"
    release_version="latest"
  fi
  if [[ "$release_version" == "latest" ]]; then
    url="https://github.com/${repo}/releases/latest/download/${APP_NAME}-egress-pool-linux-${arch}"
  else
    url="https://github.com/${repo}/releases/download/${release_version}/${APP_NAME}-egress-pool-linux-${arch}"
  fi
  asset="${APP_NAME}-egress-pool-linux-${arch}"
  checksum_url="${url}.sha256"
  tmp_dir="$(mktemp -d)"
  if ! curl_fsSL "$url" -o "${tmp_dir}/${asset}" \
    || ! curl_fsSL "$checksum_url" -o "${tmp_dir}/${asset}.sha256"; then
    rm -rf "$tmp_dir"
    red "智能出口池 helper 或强制校验文件下载失败。"
    return 1
  fi
  expected="$(read_sha256_file "${tmp_dir}/${asset}.sha256" "$asset" || true)"
  if ! verify_sha256 "${tmp_dir}/${asset}" "$expected" "智能出口池 helper"; then
    rm -rf "$tmp_dir"
    return 1
  fi
  install -m 0755 "${tmp_dir}/${asset}" "$VPNGATE_SCRIPT"
  rm -rf "$tmp_dir"
}

write_vpngate_service() {
  svc_require_units || return 1
  svc_disable_now "$VPNGATE_LEGACY_SERVICE" >/dev/null 2>&1 || true
  rm -f "${UNIT_DIR}/${VPNGATE_LEGACY_SERVICE}"
  cat > "${UNIT_DIR}/${VPNGATE_SERVICE}" <<EOF
[Unit]
Description=${APP_NAME} smart egress pool
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=${VPNGATE_SCRIPT} run
Restart=always
RestartSec=8s
UMask=0077
LimitNOFILE=65536
TasksMax=512
MemoryMax=1G
NoNewPrivileges=true
PrivateTmp=true
ProtectHome=true
ProtectSystem=strict
ReadWritePaths=${VPNGATE_DIR} -${VPNGATE_LEGACY_DIR} /run
CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_RAW
AmbientCapabilities=CAP_NET_ADMIN CAP_NET_RAW
LockPersonality=true
RestrictRealtime=true
RestrictSUIDSGID=true
SystemCallArchitectures=native
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
EOF
}

vpngate_front_protocol() {
  if [[ -x "$VPNGATE_SCRIPT" ]]; then
    "$VPNGATE_SCRIPT" front-protocol 2>/dev/null || printf 'vless\n'
  else
    printf 'vless\n'
  fi
}

vpngate_front_protocol_label() {
  case "${1:-$(vpngate_front_protocol)}" in
    hy2) printf 'Hysteria2' ;;
    anytls) printf 'AnyTLS' ;;
    ss2022) printf 'Shadowsocks-2022' ;;
    argo) printf 'Argo' ;;
    *) printf 'VLESS/REALITY' ;;
  esac
}

vpngate_front_protocol_installed() {
  case "$1" in
    vless) has_vless_install ;;
    hy2) has_hy2_install ;;
    anytls) has_anytls_install ;;
    ss2022) has_ss2022_install ;;
    argo) has_argo_install ;;
    *) return 1 ;;
  esac
}

vpngate_front_protocol_ready() {
  local protocol="$1"
  case "$protocol" in
    vless)
      has_vless_install || { red "请先安装 VLESS-TCP-REALITY。"; return 1; }
      ;;
    hy2)
      has_hy2_install || { red "请先安装 Hysteria2。"; return 1; }
      ;;
    anytls)
      has_anytls_install || { red "请先安装 AnyTLS。"; return 1; }
      ;;
    ss2022)
      has_ss2022_install || { red "请先安装 Shadowsocks-2022。"; return 1; }
      ;;
    argo)
      has_argo_install || { red "请先安装 Argo。"; return 1; }
      ;;
    *)
      red "未知入口协议: $protocol"
      return 1
      ;;
  esac
}

choose_vpngate_front_protocol() {
  local choice current protocol

  install_vpngate_manager_script
  current="$(vpngate_front_protocol)"
  echo
  echo "请选择智能出口池客户端入口协议："
  echo "1) Hysteria2（推荐）"
  echo "2) VLESS/REALITY"
  echo "3) AnyTLS"
  echo "4) Shadowsocks-2022"
  echo "5) Argo"
  echo
  read -r -p "请选择 [1-5，回车保持 $(vpngate_front_protocol_label "$current")]: " choice
  case "$choice" in
    1) protocol="hy2" ;;
    2) protocol="vless" ;;
    3) protocol="anytls" ;;
    4) protocol="ss2022" ;;
    5) protocol="argo" ;;
    "") protocol="$current" ;;
    *) yellow "无效选项，保持 $(vpngate_front_protocol_label "$current")"; protocol="$current" ;;
  esac

  vpngate_front_protocol_ready "$protocol" || return 1
  "$VPNGATE_SCRIPT" set-front-protocol "$protocol" >/dev/null
  VPNGATE_SELECTED_FRONT_PROTOCOL="$protocol"
  green "智能出口池入口协议：$(vpngate_front_protocol_label "$protocol")"
}

choose_vpngate_front_protocol_for_full_install() {
  local choice protocol

  install_vpngate_manager_script
  echo
  echo "请选择智能出口池客户端入口协议："
  echo "1) Hysteria2（推荐）"
  echo "2) VLESS/REALITY"
  echo "3) AnyTLS"
  echo "4) Shadowsocks-2022"
  echo "5) Argo"
  echo
  read -r -p "请选择 [默认: 1]: " choice
  case "${choice:-1}" in
    1) protocol="hy2" ;;
    2) protocol="vless" ;;
    3) protocol="anytls" ;;
    4) protocol="ss2022" ;;
    5) protocol="argo" ;;
    *) yellow "无效选项，使用 Hysteria2"; protocol="hy2" ;;
  esac

  vpngate_front_protocol_ready "$protocol" || return 1
  "$VPNGATE_SCRIPT" set-front-protocol "$protocol" >/dev/null
  VPNGATE_SELECTED_FRONT_PROTOCOL="$protocol"
  green "智能出口池入口协议：$(vpngate_front_protocol_label "$protocol")"
}

run_vpngate_top20_refresh() {
  local service_was_active=0 legacy_was_active=0 sing_box_was_active=0
  local refresh_snapshot service_unit had_egress=0 had_service_unit=0 had_sing_box_cfg=0

  install_vpngate_deps || return 1
  install_vpngate_manager_script || return 1

  [[ ! -L "$VPNGATE_DIR" ]] || { red "拒绝刷新符号链接形式的出口池目录。"; return 1; }
  apply_state_dir_permissions || return 1
  refresh_snapshot="$(mktemp -d "${STATE_DIR}/.egress-refresh.XXXXXX")" || return 1
  chmod 0700 "$refresh_snapshot"
  service_unit="${UNIT_DIR}/${VPNGATE_SERVICE}"
  if [[ -d "$VPNGATE_DIR" ]]; then
    cp -a -- "$VPNGATE_DIR" "${refresh_snapshot}/egress" || { rm -rf -- "$refresh_snapshot"; return 1; }
    had_egress=1
  fi
  if [[ -f "$service_unit" && ! -L "$service_unit" ]]; then
    cp -p -- "$service_unit" "${refresh_snapshot}/egress.service" || { rm -rf -- "$refresh_snapshot"; return 1; }
    had_service_unit=1
  fi
  if [[ -f "$SING_BOX_CFG" && ! -L "$SING_BOX_CFG" ]]; then
    cp -p -- "$SING_BOX_CFG" "${refresh_snapshot}/sing-box.json" || { rm -rf -- "$refresh_snapshot"; return 1; }
    had_sing_box_cfg=1
  fi

  if svc_is_active "$VPNGATE_SERVICE"; then
    service_was_active=1
  fi
  if svc_is_active "$VPNGATE_LEGACY_SERVICE"; then
    legacy_was_active=1
  fi
  if svc_is_active "$SING_BOX_SERVICE"; then
    sing_box_was_active=1
  fi

  rollback_vpngate_refresh() {
    svc_stop "$VPNGATE_SERVICE" >/dev/null 2>&1 || true
    rm -rf -- "$VPNGATE_DIR"
    if [[ "$had_egress" == "1" ]]; then
      mv -T -- "${refresh_snapshot}/egress" "$VPNGATE_DIR" || true
    fi
    if [[ "$had_service_unit" == "1" ]]; then
      cp -p -- "${refresh_snapshot}/egress.service" "$service_unit" || true
    else
      rm -f -- "$service_unit"
    fi
    if [[ "$had_sing_box_cfg" == "1" ]]; then
      cp -p -- "${refresh_snapshot}/sing-box.json" "$SING_BOX_CFG" || true
    else
      rm -f -- "$SING_BOX_CFG"
    fi
    svc_daemon_reload >/dev/null 2>&1 || true
    if [[ "$sing_box_was_active" == "1" ]]; then
      svc_restart "$SING_BOX_SERVICE" >/dev/null 2>&1 || true
    else
      svc_stop "$SING_BOX_SERVICE" >/dev/null 2>&1 || true
    fi
    [[ "$service_was_active" == "0" ]] || svc_start "$VPNGATE_SERVICE" >/dev/null 2>&1 || true
    [[ "$legacy_was_active" == "0" ]] || svc_start "$VPNGATE_LEGACY_SERVICE" >/dev/null 2>&1 || true
    rm -rf -- "$refresh_snapshot"
    unset -f rollback_vpngate_refresh
  }

  svc_stop "$VPNGATE_SERVICE" >/dev/null 2>&1 || true
  svc_stop "$VPNGATE_LEGACY_SERVICE" >/dev/null 2>&1 || true
  if ! mkdir -p "$VPNGATE_DIR"; then
    rollback_vpngate_refresh
    return 1
  fi

  if ! "$VPNGATE_SCRIPT" refresh \
    --top "$VPNGATE_DEFAULT_TOP_N" \
    --port-start "$VPNGATE_DEFAULT_PORT_START" \
    --port-end "$VPNGATE_DEFAULT_PORT_END" \
    --front-protocol "${VPNGATE_SELECTED_FRONT_PROTOCOL:-$(vpngate_front_protocol)}" \
    --min-uptime-days "$VPNGATE_DEFAULT_MIN_UPTIME_DAYS" \
    --progress; then
    red "智能出口池刷新失败，正在恢复刷新前的服务状态。"
    rollback_vpngate_refresh
    return 1
  fi

  local cfg_rc=0
  set +e
  ( trap - ERR; set -Eeuo pipefail; write_sing_box_config && write_vpngate_service && svc_daemon_reload )
  cfg_rc=$?
  set -e
  if (( cfg_rc != 0 )); then
    red "出口池已生成，但服务配置写入失败；正在尝试恢复服务。"
    rollback_vpngate_refresh
    return 1
  fi
  svc_enable "$VPNGATE_SERVICE" >/dev/null 2>&1 || true
  if ! svc_restart "$VPNGATE_SERVICE"; then
    red "智能出口池服务启动失败。"
    rollback_vpngate_refresh
    return 1
  fi

  refresh_subscription_service || yellow "出口池已启动，但在线订阅刷新失败，请稍后重试。"
  build_combined_subscription_files || yellow "出口池已启动，但本地聚合订阅生成失败，请稍后重试。"

  rm -rf -- "$refresh_snapshot"
  unset -f rollback_vpngate_refresh
  green "智能出口池已刷新并启动。"
  echo "已生成 TOP20 客户端节点；返回本菜单后选择 4 可查看节点 URI 和智能订阅链接。"
}

refresh_vpngate_top20() {
  require_root

  if ! load_state || [[ -z "${DOMAIN:-}" ]]; then
    red "请先完成主安装，确保已有域名用于订阅中的出口池节点地址。"
    return 1
  fi

  choose_vpngate_front_protocol || return 1
  run_vpngate_top20_refresh
}

select_vpngate_front_protocol_menu() {
  require_root

  if ! load_state; then
    red "请先完成主安装。"
    return 1
  fi

  install_vpngate_manager_script
  choose_vpngate_front_protocol || return 1
  if has_vpngate_install; then
    write_sing_box_config
    refresh_subscription_service || true
    build_combined_subscription_files || true
  fi
}

show_vpngate_top20_status() {
  local service_status

  if [[ ! -x "$VPNGATE_SCRIPT" ]]; then
    red "未安装智能出口池管理器"
    return 1
  fi
  "$VPNGATE_SCRIPT" status || true
  service_status="$(svc_active_state "$VPNGATE_SERVICE" 2>/dev/null || true)"
  echo
  printf 'TOP20 服务状态: %b\n' "$(colorize_service_state "${service_status:-unknown}")"
  echo
  svc_status "$VPNGATE_SERVICE" --no-pager -l | sed -n '1,24p' || true
}

show_vpngate_top20_nodes() {
  local protocol egress_uris sub_url

  if [[ ! -x "$VPNGATE_SCRIPT" ]]; then
    red "未安装智能出口池管理器"
    return 1
  fi

  if load_state && has_vpngate_install; then
    protocol="$(vpngate_front_protocol)"
    echo
    cyan "============== TOP20 客户端节点 =============="
    echo "入口协议: $(vpngate_front_protocol_label "$protocol")"
    echo "下面的链接才是导入代理软件使用的客户端节点；status 中的 port 是 VPS 内部出口端口，不能直接导入。"
    echo
    egress_uris="$(emit_vpngate_uri_nodes || true)"
    if [[ -n "$egress_uris" ]]; then
      printf '%s\n' "$egress_uris"
    else
      yellow "暂未生成 TOP20 客户端节点，请确认入口协议已安装并重新刷新订阅。"
    fi
    echo
    if has_subscription_service && [[ -n "${DOMAIN:-}" && -n "${SUB_PORT:-}" && -n "${SUB_PATH:-}" ]]; then
      sub_url="$(subscription_url)"
      print_subscription_links "$sub_url"
    elif [[ -f "$COMBO_SUB_RAW_TXT" || -f "$COMBO_SUB_B64_TXT" ]]; then
      echo "合并订阅原文文件: $COMBO_SUB_RAW_TXT"
      echo "合并订阅 Base64 文件: $COMBO_SUB_B64_TXT"
    fi
    cyan "==============================================="
  else
    yellow "未检测到可用的 TOP20 出口节点，请先安装 / 刷新 TOP20。"
  fi
}

remove_vpngate_top20() {
  require_root

  yellow "将停止智能出口池服务，并删除其运行配置与订阅节点。"
  read -r -p "确认移除？[y/N]: " ans
  [[ "$ans" =~ ^[Yy]$ ]] || return 0

  svc_disable_now "$VPNGATE_SERVICE" >/dev/null 2>&1 || true
  svc_disable_now "$VPNGATE_LEGACY_SERVICE" >/dev/null 2>&1 || true
  rm -f "${UNIT_DIR}/${VPNGATE_SERVICE}"
  rm -f "${UNIT_DIR}/${VPNGATE_LEGACY_SERVICE}"
  rm -rf "$VPNGATE_DIR" "$VPNGATE_LEGACY_DIR"
  svc_daemon_reload >/dev/null 2>&1 || true

  load_state || true
  if has_sing_box_protocol_install; then
    write_sing_box_config || yellow "移除出口池后重写 sing-box 配置失败，请手动检查。"
  fi
  refresh_subscription_service || true
  build_combined_subscription_files || true
  green "智能出口池已移除。"
}

vpngate_top20_menu() {
  while true; do
    clear || true
    cat <<EOF
=============================================
        智能出口池聚合订阅
=============================================
1) 安装 / 刷新 TOP20 ISP/住宅出口
2) 选择 TOP20 入口协议
3) 查看当前 TOP20 ISP/住宅状态
4) 查看 TOP20 客户端节点信息
5) 停止并移除 TOP20
0) 返回
=============================================
EOF
    read -r -p "请选择 [0-5]: " choice || break
    case "$choice" in
      1) run_locked_menu_action refresh_vpngate_top20; pause ;;
      2) run_locked_menu_action select_vpngate_front_protocol_menu; pause ;;
      3) run_menu_action show_vpngate_top20_status; pause ;;
      4) run_menu_action show_vpngate_top20_nodes; pause ;;
      5) run_locked_menu_action remove_vpngate_top20; pause ;;
      0) return 0 ;;
      *) yellow "无效选项"; pause ;;
    esac
  done
}

download_xanmod_key() {
  local output="$1"
  local url="https://dl.xanmod.org/archive.key" tmp fingerprint gpg_home
  local -a fingerprints=()

  tmp="$(mktemp)"
  gpg_home="$(mktemp -d)"
  chmod 0700 "$gpg_home"
  yellow "下载并验证 XanMod 官方 GPG key 指纹。"
  if ! curl_fsSL "$url" -o "$tmp"; then
    rm -f "$tmp"
    rm -rf "$gpg_home"
    red "XanMod GPG key 下载失败。"
    return 1
  fi
  if ! gpg --homedir "$gpg_home" --batch --quiet --import "$tmp" >/dev/null 2>&1; then
    rm -f "$tmp"
    rm -rf "$gpg_home"
    red "XanMod GPG key 导入隔离 keyring 失败。"
    return 1
  fi
  mapfile -t fingerprints < <(
    gpg --homedir "$gpg_home" --batch --with-colons --list-keys 2>/dev/null \
      | awk -F: '$1 == "pub" {want=1; next} want && $1 == "fpr" {print toupper($10); want=0}'
  )
  fingerprint="${fingerprints[0]:-}"
  if [[ "${#fingerprints[@]}" -ne 1 || "$fingerprint" != "$XANMOD_KEY_FINGERPRINT" ]]; then
    rm -f "$tmp"
    rm -rf "$gpg_home"
    red "XanMod GPG key 指纹不匹配，拒绝添加内核仓库。"
    red "expected: ${XANMOD_KEY_FINGERPRINT}"
    red "actual:   ${fingerprint:-missing}"
    return 1
  fi
  if ! gpg --homedir "$gpg_home" --batch --armor --export "$XANMOD_KEY_FINGERPRINT" > "$output"; then
    rm -f "$tmp" "$output"
    rm -rf "$gpg_home"
    return 1
  fi
  rm -f "$tmp"
  rm -rf "$gpg_home"
}

detect_apt_codename() {
  local codename=""

  if command -v lsb_release >/dev/null 2>&1; then
    codename="$(lsb_release -sc 2>/dev/null || true)"
    [[ "$codename" != "n/a" && "$codename" != "N/A" ]] || codename=""
  fi

  if [[ -z "$codename" && -r /etc/os-release ]]; then
    codename="$( (
      VERSION_CODENAME=""; UBUNTU_CODENAME=""
      # shellcheck disable=SC1091
      . /etc/os-release
      printf '%s' "${VERSION_CODENAME:-${UBUNTU_CODENAME:-}}"
    ) )"
  fi

  [[ "$codename" =~ ^[a-z0-9._-]+$ ]] || codename=""
  printf '%s' "$codename"
}

cpu_supports_x86_64_v3() {
  local flags flag
  local required_flags=(cx16 lahf_lm popcnt sse4_1 sse4_2 ssse3 avx avx2 bmi1 bmi2 f16c fma abm movbe xsave)

  [[ "$(uname -m)" == "x86_64" ]] || return 1

  if [[ -x /lib64/ld-linux-x86-64.so.2 ]] && /lib64/ld-linux-x86-64.so.2 --help 2>/dev/null | grep -Fq 'x86-64-v3 (supported'; then
    return 0
  fi

  flags="$(awk -F: '/^flags[[:space:]]*:/ {print " " $2 " "; exit}' /proc/cpuinfo 2>/dev/null || true)"
  [[ -n "$flags" ]] || return 1

  for flag in "${required_flags[@]}"; do
    [[ "$flags" == *" $flag "* ]] || return 1
  done
}

detect_x86_64_level() {
  local flags help level

  [[ "$(uname -m)" == "x86_64" ]] || return 1

  if [[ -x /lib64/ld-linux-x86-64.so.2 ]]; then
    help="$(/lib64/ld-linux-x86-64.so.2 --help 2>/dev/null || true)"
    for level in 4 3 2; do
      if printf '%s\n' "$help" | grep -Fq "x86-64-v${level} (supported"; then
        printf '%s' "$level"
        return 0
      fi
    done
  fi

  flags="$(awk -F: '/^flags[[:space:]]*:/ {print " " $2 " "; exit}' /proc/cpuinfo 2>/dev/null || true)"
  [[ -n "$flags" ]] || return 1

  if cpu_supports_x86_64_v3 && [[ "$flags" == *" avx512f "* && "$flags" == *" avx512bw "* && "$flags" == *" avx512cd "* && "$flags" == *" avx512dq "* && "$flags" == *" avx512vl "* ]]; then
    printf '4'
  elif cpu_supports_x86_64_v3; then
    printf '3'
  elif [[ "$flags" == *" cx16 "* && "$flags" == *" lahf_lm "* && "$flags" == *" popcnt "* && "$flags" == *" sse4_1 "* && "$flags" == *" sse4_2 "* && "$flags" == *" ssse3 "* ]]; then
    printf '2'
  else
    printf '1'
  fi
}

set_grub_default_first_entry() {
  local grub_file="/etc/default/grub"
  local backup_file

  [[ -f "$grub_file" ]] || return 0

  backup_file="${grub_file}.${APP_NAME}.bak.$(date +%Y%m%d%H%M%S)"
  cp -a "$grub_file" "$backup_file" 2>/dev/null || true

  if grep -q '^GRUB_DEFAULT=' "$grub_file"; then
    sed -i 's/^GRUB_DEFAULT=.*/GRUB_DEFAULT=0/' "$grub_file"
  else
    printf '\nGRUB_DEFAULT=0\n' >> "$grub_file"
  fi

  if grep -q '^GRUB_SAVEDEFAULT=' "$grub_file"; then
    sed -i 's/^GRUB_SAVEDEFAULT=.*/GRUB_SAVEDEFAULT=false/' "$grub_file"
  fi
}

refresh_grub_config() {
  if command -v update-grub >/dev/null 2>&1; then
    update-grub || yellow "update-grub 执行失败，请重启前手动确认 GRUB 默认内核。"
  elif command -v grub-mkconfig >/dev/null 2>&1 && [[ -d /boot/grub ]]; then
    grub-mkconfig -o /boot/grub/grub.cfg || yellow "grub-mkconfig 执行失败，请重启前手动确认 GRUB 默认内核。"
  else
    yellow "未找到 update-grub / grub-mkconfig，请确认重启后默认进入新内核。"
  fi
}

xanmod_package_available() {
  local pkg="$1" candidate
  candidate="$(pkg_candidate_version "$pkg")"
  [[ -n "$candidate" ]]
}

select_xanmod_package() {
  local level="$1" pkg
  local candidates=()

  case "$level" in
    1)
      candidates=("linux-xanmod-lts-x64v1")
      ;;
    2)
      candidates=("linux-xanmod-x64v2" "linux-xanmod-lts-x64v2")
      ;;
    3)
      candidates=("linux-xanmod-x64v3" "linux-xanmod-lts-x64v3")
      ;;
    4)
      candidates=("linux-xanmod-x64v3" "linux-xanmod-lts-x64v3")
      ;;
    *)
      candidates=("linux-xanmod-x64v3" "linux-xanmod-lts-x64v3")
      ;;
  esac

  for pkg in "${candidates[@]}"; do
    if xanmod_package_available "$pkg"; then
      printf '%s' "$pkg"
      return 0
    fi
  done

  return 1
}

install_bbrv3_kernel() {
  local codename cpu_level current_kernel install_pkg="" key_tmp

  current_kernel="$(uname -r 2>/dev/null || true)"
  if [[ "$current_kernel" == *xanmod* ]]; then
    green "当前已运行 XanMod 内核：${current_kernel}"
    enable_bbr
    return 0
  fi

  if command -v systemd-detect-virt >/dev/null 2>&1 && systemd-detect-virt --container --quiet 2>/dev/null; then
    yellow "检测到容器虚拟化环境（LXC/OpenVZ/Docker），无法替换内核；将仅应用当前内核可用的 TCP/BBR 调优。"
    enable_bbr
    return 0
  fi

  if ! pkg_manager_is_apt; then
    yellow "当前系统非 APT 系，跳过 XanMod 内核安装；将仅应用当前内核可用的 TCP/BBR 调优。"
    enable_bbr
    return 0
  fi

  cpu_level="$(detect_x86_64_level || true)"
  if [[ -z "$cpu_level" ]]; then
    yellow "当前 CPU / 虚拟化环境暂不支持自动选择 XanMod x86_64 内核包。"
    yellow "将继续安装协议，并应用当前内核可用的 TCP/BBR 调优。"
    enable_bbr
    return 0
  fi

  codename="$(detect_apt_codename)"
  if [[ -z "$codename" ]]; then
    yellow "无法识别 Debian / Ubuntu 发行版代号，跳过 XanMod 源。"
    yellow "将继续安装协议，并应用当前内核可用的 TCP/BBR 调优。"
    enable_bbr
    return 0
  fi

  if ! curl_fsSL -I "https://deb.xanmod.org/dists/${codename}/Release" >/dev/null 2>&1; then
    yellow "XanMod 官方源已不提供发行版 ${codename} 的 Release（例如已停更的旧版系统），跳过更换内核。"
    yellow "将继续安装协议，并应用当前内核可用的 TCP/BBR 调优。"
    enable_bbr
    return 0
  fi

  yellow "正在添加 XanMod 官方源并安装适配 CPU x86-64-v${cpu_level} 的 BBRv3 内核。"
  mkdir -p "$(dirname "$XANMOD_KEYRING")"
  key_tmp="$(mktemp)"
  if ! download_xanmod_key "$key_tmp"; then
    rm -f "$key_tmp"
    yellow "将跳过强制更换 XanMod 内核，继续安装协议并应用当前内核可用的 TCP/BBR 调优。"
    enable_bbr
    return 0
  fi
  if ! gpg --dearmor --yes -o "$XANMOD_KEYRING" "$key_tmp"; then
    rm -f "$key_tmp"
    yellow "XanMod GPG key 转换失败，将跳过强制更换内核并继续安装协议。"
    enable_bbr
    return 0
  fi
  rm -f "$key_tmp"
  chmod 0644 "$XANMOD_KEYRING"
  printf 'deb [signed-by=%s] https://deb.xanmod.org %s main\n' "$XANMOD_KEYRING" "$codename" > "$XANMOD_APT_LIST"

  if ! apt_get_update_resilient; then
    rm -f "$XANMOD_APT_LIST" "$XANMOD_KEYRING"
    yellow "XanMod 源刷新失败，已清理该源并跳过更换内核，继续安装协议。"
    enable_bbr
    return 0
  fi
  install_pkg="$(select_xanmod_package "$cpu_level" || true)"
  if [[ -z "$install_pkg" ]]; then
    rm -f "$XANMOD_APT_LIST" "$XANMOD_KEYRING"
    yellow "XanMod 源中未找到适配 x86-64-v${cpu_level} 的可用内核包，已清理该源。"
    yellow "将跳过强制更换 XanMod 内核，继续安装协议并应用当前内核可用的 TCP/BBR 调优。"
    enable_bbr
    return 0
  fi
  yellow "将安装 XanMod 内核包：${install_pkg}"
  if [[ "$cpu_level" == "4" && "$install_pkg" == *x64v3* ]]; then
    yellow "说明：XanMod 当前常用包以 x64v3 为主，x86-64-v4 CPU 使用 x64v3 包。"
  fi

  if ! pkg_install "$install_pkg"; then
    rm -f "$XANMOD_APT_LIST" "$XANMOD_KEYRING"
    yellow "${install_pkg} 安装失败，将跳过强制更换 XanMod 内核，继续安装协议。"
    enable_bbr
    return 0
  fi
  set_grub_default_first_entry
  refresh_grub_config
  enable_bbr 1

  if [[ "$(uname -r 2>/dev/null || true)" == *xanmod* ]]; then
    green "BBRv3 / XanMod 内核已生效：$(uname -r)"
  else
    BBRV3_REBOOT_REQUIRED="1"
    yellow "BBRv3 / XanMod 内核已安装，重启 VPS 后才会真正生效。"
    yellow "建议安装完成、保存节点后执行: reboot"
  fi
}

detect_memory_mb() {
  awk '/MemTotal:/ {printf "%d", $2 / 1024; exit}' /proc/meminfo 2>/dev/null || printf '0'
}

calculate_bbr_buffer_mb() {
  local mem_mb
  mem_mb="$(detect_memory_mb)"

  if ! [[ "$mem_mb" =~ ^[0-9]+$ ]] || [[ "$mem_mb" -le 0 ]]; then
    printf '16'
  elif [[ "$mem_mb" -lt 1024 ]]; then
    printf '8'
  elif [[ "$mem_mb" -lt 4096 ]]; then
    printf '16'
  elif [[ "$mem_mb" -lt 8192 ]]; then
    printf '32'
  else
    printf '64'
  fi
}

clean_bbr_sysctl_conflicts() {
  local file="/etc/sysctl.conf"

  if [[ -f "$file" ]] && grep -Eq '^[[:space:]]*net\.(core\.(default_qdisc|rmem_max|wmem_max)|ipv4\.(tcp_congestion_control|tcp_rmem|tcp_wmem))[[:space:]]*=' "$file"; then
    yellow "检测到 /etc/sysctl.conf 存在用户网络调优；本项目不会改写该文件。"
    yellow "若参数冲突，请在确认后手动调整。"
  fi
}

clean_dual_stack_sysctl_conflicts() {
  local file="/etc/sysctl.conf"

  if [[ -f "$file" ]] && grep -Eq '^[[:space:]]*net\.ipv6\.bindv6only[[:space:]]*=' "$file"; then
    yellow "检测到 /etc/sysctl.conf 已定义 net.ipv6.bindv6only；本项目不会改写用户配置。"
  fi
}

ipv6_stack_available() {
  local disabled

  [[ -d /proc/sys/net/ipv6 ]] || return 1
  disabled="$(cat /proc/sys/net/ipv6/conf/all/disable_ipv6 2>/dev/null || printf '0')"
  [[ "$disabled" != "1" ]]
}

public_sing_box_listen_addr() {
  if ipv6_stack_available; then
    printf '::'
  else
    printf '0.0.0.0'
  fi
}

ensure_dual_stack_ipv6_bind() {
  if ! ipv6_stack_available; then
    return 0
  fi

  if ! sysctl_available; then
    yellow "未找到 sysctl，无法自动设置 IPv6 双栈监听；将继续写入配置。"
    return 0
  fi

  clean_dual_stack_sysctl_conflicts
  mkdir -p "$(dirname "$DUAL_STACK_SYSCTL")"
  cat > "$DUAL_STACK_SYSCTL" <<EOF
# Generated by ${APP_NAME}. Keep IPv6 wildcard listeners dual-stack.
net.ipv6.bindv6only = 0
EOF

  if ! sysctl_apply_file "$DUAL_STACK_SYSCTL"; then
    yellow "IPv6 双栈监听参数应用失败；如域名使用 AAAA，请确认系统允许 IPv6 socket 接收 IPv4 映射连接。"
  fi
}

enable_bbr() {
  local force_persist_bbr="${1:-0}"
  local buffer_bytes buffer_mb cc core_buffer_bytes optmem_bytes qdisc available want_bbr=0

  if ! sysctl_available; then
    yellow "未找到 sysctl，已跳过 TCP/BBR 调优。"
    return 0
  fi

  clean_bbr_sysctl_conflicts
  buffer_mb="$(calculate_bbr_buffer_mb)"
  buffer_bytes=$((buffer_mb * 1024 * 1024))
  core_buffer_bytes=$((buffer_bytes * 2))
  if [[ "$core_buffer_bytes" -gt 67108864 ]]; then
    core_buffer_bytes=67108864
  fi
  optmem_bytes=262144

  modprobe tcp_bbr >/dev/null 2>&1 || true
  available="$(sysctl_read net.ipv4.tcp_available_congestion_control)"
  if printf '%s\n' "$available" | grep -qw bbr; then
    want_bbr=1
  elif [[ "$force_persist_bbr" == "1" ]]; then
    want_bbr=1
    yellow "当前旧内核未提供 BBR，但已写入重启后供 XanMod 内核生效的 BBR 配置。"
  else
    yellow "当前内核未提供 BBR，将先应用通用 TCP 调优。可用拥塞控制: ${available:-unknown}"
  fi

  mkdir -p "$(dirname "$BBR_SYSCTL")"
  cat > "$BBR_SYSCTL" <<EOF
# Generated by ${APP_NAME}. Optimized for TCP/UDP proxy throughput and latency.
net.core.default_qdisc = fq
net.core.somaxconn = 65535
net.core.netdev_max_backlog = 65536
net.core.rmem_default = 262144
net.core.wmem_default = 262144
net.core.rmem_max = ${core_buffer_bytes}
net.core.wmem_max = ${core_buffer_bytes}
net.core.optmem_max = ${optmem_bytes}
net.ipv4.tcp_rmem = 4096 87380 ${buffer_bytes}
net.ipv4.tcp_wmem = 4096 65536 ${buffer_bytes}
net.ipv4.tcp_max_syn_backlog = 65535
net.ipv4.tcp_fastopen = 3
net.ipv4.tcp_mtu_probing = 1
net.ipv4.tcp_notsent_lowat = 16384
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.tcp_no_metrics_save = 1
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_fin_timeout = 15
net.ipv4.tcp_keepalive_time = 60
net.ipv4.tcp_keepalive_intvl = 10
net.ipv4.tcp_keepalive_probes = 6
net.ipv4.tcp_syncookies = 1
net.ipv4.udp_rmem_min = 8192
net.ipv4.udp_wmem_min = 8192
net.ipv4.ip_local_port_range = 32768 60999
fs.file-max = 2097152
EOF

  if [[ "$want_bbr" == "1" ]]; then
    printf 'net.ipv4.tcp_congestion_control = bbr\n' >> "$BBR_SYSCTL"
    if [[ -d /etc/modules-load.d ]]; then
      printf 'tcp_bbr\nsch_fq\n' > "/etc/modules-load.d/99-${APP_NAME}-bbr.conf" 2>/dev/null || true
    fi
  fi

  if ! sysctl_apply_file "$BBR_SYSCTL"; then
    yellow "部分 sysctl 参数在当前环境未能立即应用（如受限容器），配置已写入 ${BBR_SYSCTL}。"
  fi

  cc="$(sysctl_read net.ipv4.tcp_congestion_control)"
  qdisc="$(sysctl_read net.core.default_qdisc)"
  if [[ "$cc" == "bbr" ]]; then
    green "TCP/BBR 调优已应用：tcp_congestion_control=${cc}, default_qdisc=${qdisc:-unknown}, tcp_buffer=${buffer_mb}MB"
  else
    green "TCP 调优已应用；当前拥塞控制为: ${cc:-unknown}, default_qdisc=${qdisc:-unknown}, tcp_buffer=${buffer_mb}MB"
  fi
}

write_service_limit_dropin() {
  local dir="$1"
  local file="$2"

  # LimitNOFILE / TasksMax drop-ins are a systemd-only mechanism.
  if ! svc_supports_units; then
    return 0
  fi

  mkdir -p "$dir"
  cat > "$file" <<EOF
[Service]
LimitNOFILE=262144
TasksMax=4096
EOF
}

write_sing_box_service_tuning() {
  write_service_limit_dropin "$SING_BOX_SERVICE_TUNING_DIR" "$SING_BOX_SERVICE_TUNING"
}

write_xray_service_tuning() {
  write_sing_box_service_tuning
}

write_anytls_service_tuning() {
  write_service_limit_dropin "$SING_BOX_SERVICE_TUNING_DIR" "$SING_BOX_SERVICE_TUNING"
}

write_ss2022_service_tuning() {
  write_service_limit_dropin "$SING_BOX_SERVICE_TUNING_DIR" "$SING_BOX_SERVICE_TUNING"
}

sing_box_cmd() {
  if [[ -x "$SING_BOX_BIN" ]]; then
    printf '%s\n' "$SING_BOX_BIN"
    return 0
  fi

  return 1
}

sing_box_installed_version() {
  [[ -x "$SING_BOX_BIN" ]] || return 1
  "$SING_BOX_BIN" version 2>/dev/null | awk 'NR == 1 { print $3; exit }'
}

install_sing_box() {
  local force_check="${1:-${VXR_CHECK_LATEST_SING_BOX:-0}}"
  local validate_existing_cfg="${2:-0}"
  local bin version_line installed_ver target_ver arch expected url asset info tmp_dir extracted pending

  if [[ "${SING_BOX_BINARY_VERIFIED:-0}" == "1" && "$force_check" != "1" && -x "$SING_BOX_BIN" ]]; then
    return 0
  fi

  installed_ver="$(sing_box_installed_version || true)"
  # On routine local config writes, reuse an already installed working sing-box
  # binary without hitting GitHub unless a fresh install or explicit upgrade requested it.
  if [[ -n "$installed_ver" && "$force_check" != "1" ]]; then
    if [[ "${SING_BOX_VERSION:-latest}" == "latest" || "${SING_BOX_VERSION#v}" == "$installed_ver" ]]; then
      SING_BOX_RESOLVED_VERSION="$installed_ver"
      SING_BOX_BINARY_VERIFIED="1"
      if [[ "${SING_BOX_VERSION_PRINTED:-0}" != "1" ]]; then
        green "sing-box 已就绪：sing-box version ${installed_ver}"
        SING_BOX_VERSION_PRINTED="1"
      fi
      return 0
    fi
  fi

  if ! info="$(sing_box_asset_info)"; then
    if [[ -n "$installed_ver" && -x "$SING_BOX_BIN" ]]; then
      yellow "无法解析远程 sing-box 版本信息，将继续使用本机已安装的 v${installed_ver}。"
      SING_BOX_RESOLVED_VERSION="$installed_ver"
      SING_BOX_BINARY_VERIFIED="1"
      return 0
    fi
    red "当前架构不受支持，或自定义 SING_BOX_VERSION 时无法获取合法 SHA256。"
    return 1
  fi
  read -r target_ver arch expected url <<< "$info"
  if [[ -n "$installed_ver" && "$installed_ver" == "$target_ver" && "${VXR_FORCE_SING_BOX_REINSTALL:-0}" != "1" ]]; then
    SING_BOX_RESOLVED_VERSION="$installed_ver"
    SING_BOX_BINARY_VERIFIED="1"
    if [[ "${SING_BOX_VERSION_PRINTED:-0}" != "1" ]]; then
      green "sing-box 已是最新稳定版：v${installed_ver}"
      SING_BOX_VERSION_PRINTED="1"
    fi
    return 0
  fi

  asset="sing-box-${target_ver}-linux-${arch}.tar.gz"
  tmp_dir="$(mktemp -d)"
  yellow "正在安装经 SHA256 校验的 sing-box v${target_ver} (linux/${arch})..."
  if ! curl_fsSL "$url" -o "${tmp_dir}/${asset}" \
    || ! verify_sha256 "${tmp_dir}/${asset}" "$expected" "sing-box v${target_ver}" \
    || ! tar -xzf "${tmp_dir}/${asset}" --no-same-owner --no-same-permissions -C "$tmp_dir"; then
    rm -rf -- "$tmp_dir"
    if [[ -n "$installed_ver" && -x "$SING_BOX_BIN" && "$force_check" != "1" ]]; then
      yellow "sing-box 下载失败，回退继续使用本机已安装的 v${installed_ver}。"
      SING_BOX_RESOLVED_VERSION="$installed_ver"
      SING_BOX_BINARY_VERIFIED="1"
      return 0
    fi
    return 1
  fi
  extracted="${tmp_dir}/sing-box-${target_ver}-linux-${arch}/sing-box"
  if [[ ! -f "$extracted" || -L "$extracted" ]]; then
    rm -rf -- "$tmp_dir"
    red "sing-box 发布包结构不符合预期。"
    return 1
  fi
  chmod 0755 "$extracted"
  version_line="$("$extracted" version 2>/dev/null | head -n 1 || true)"
  if [[ "$(awk '{print $3}' <<<"$version_line")" != "$target_ver" ]]; then
    rm -rf -- "$tmp_dir"
    red "sing-box 二进制版本与目标版本不一致：${version_line:-unknown}"
    return 1
  fi

  # During in-place kernel upgrades, validate the live config against the new
  # binary BEFORE swapping so an incompatible release never breaks a working node.
  if [[ "$validate_existing_cfg" == "1" && -f "$SING_BOX_CFG" ]]; then
    if ! "$extracted" check -c "$SING_BOX_CFG" >/dev/null 2>&1; then
      red "新版 sing-box v${target_ver} 校验当前配置 ${SING_BOX_CFG} 未通过，已中止替换以保护现有服务！"
      "$extracted" check -c "$SING_BOX_CFG" >&2 || true
      rm -rf -- "$tmp_dir"
      return 1
    fi
  fi

  install -d -m 0755 "$(dirname "$SING_BOX_BIN")"
  pending="${SING_BOX_BIN}.new.$$"
  [[ ! -e "$pending" && ! -L "$pending" ]] || { rm -rf -- "$tmp_dir"; red "sing-box 暂存路径冲突"; return 1; }
  if ! (
    trap 'rm -f -- "$pending"; rm -rf -- "$tmp_dir"' EXIT INT TERM HUP
    install -m 0755 "$extracted" "$pending" && mv -Tf -- "$pending" "$SING_BOX_BIN"
  ); then
    red "sing-box 原子安装失败。"
    return 1
  fi
  bin="$SING_BOX_BIN"

  if [[ -z "$bin" || ! -x "$bin" ]]; then
    red "sing-box 安装失败：未找到可执行文件"
    return 1
  fi

  SING_BOX_BIN="$bin"
  SING_BOX_RESOLVED_VERSION="$target_ver"
  SING_BOX_BINARY_VERIFIED="1"
  if [[ "${SING_BOX_VERSION_PRINTED:-0}" != "1" ]]; then
    version_line="$("$SING_BOX_BIN" version | head -n 1 || true)"
    if [[ -n "$version_line" ]]; then
      green "sing-box 已就绪：${version_line}"
    fi
    SING_BOX_VERSION_PRINTED="1"
  fi
}

upgrade_sing_box_kernel() {
  require_root
  local old_ver new_ver backup_bin=""
  old_ver="$(sing_box_installed_version || printf '未安装')"
  yellow "当前 sing-box 版本: ${old_ver}，正在检查 SagerNet/sing-box 最新稳定版..."
  if [[ -x "$SING_BOX_BIN" ]]; then
    backup_bin="$(mktemp "${SING_BOX_BIN}.bak.XXXXXX")"
    cp -p -- "$SING_BOX_BIN" "$backup_bin"
  fi
  SING_BOX_VERSION="${SING_BOX_VERSION:-latest}"
  SING_BOX_BINARY_VERIFIED="0"
  SING_BOX_VERSION_PRINTED="0"
  if ! install_sing_box 1 1; then
    [[ -n "$backup_bin" ]] && rm -f -- "$backup_bin"
    return 1
  fi
  new_ver="$(sing_box_installed_version || printf 'unknown')"
  if [[ "$old_ver" == "$new_ver" ]]; then
    [[ -n "$backup_bin" ]] && rm -f -- "$backup_bin"
    green "当前已是最新稳定版 sing-box v${new_ver}，无需重启。"
    return 0
  fi

  if svc_is_active "$SING_BOX_SERVICE" 2>/dev/null; then
    svc_restart "$SING_BOX_SERVICE" || true
    sleep 1
    if ! svc_is_active "$SING_BOX_SERVICE" 2>/dev/null; then
      red "升级到 sing-box v${new_ver} 后服务未能保持 active，正在回滚到 v${old_ver}..."
      if [[ -n "$backup_bin" && -x "$backup_bin" ]]; then
        mv -Tf -- "$backup_bin" "$SING_BOX_BIN"
        svc_restart "$SING_BOX_SERVICE" || true
      fi
      return 1
    fi
  fi
  if has_socks5_install && svc_is_active "$SOCKS5_SERVICE" 2>/dev/null; then
    svc_restart "$SOCKS5_SERVICE" || true
  fi
  [[ -n "$backup_bin" ]] && rm -f -- "$backup_bin"
  green "sing-box 内核已安全升级：${old_ver} -> ${new_ver}"
}

install_xray() {
  install_sing_box "$@"
}

install_acme() {
  local tmp_dir="" archive extracted expected effective_email
  if [[ "${ACME_BINARY_VERIFIED:-0}" == "1" && -x "$ACME_SH" ]]; then
    return 0
  fi
  if [[ "$ACME_SH_VERSION" == "$ACME_SH_DEFAULT_VERSION" ]]; then
    expected="${ACME_SH_ARCHIVE_SHA256:-$ACME_SH_DEFAULT_SHA256}"
  else
    expected="${ACME_SH_ARCHIVE_SHA256:-}"
    if [[ -z "$expected" ]]; then
      red "自定义 ACME_SH_VERSION (${ACME_SH_VERSION}) 时必须提供 ACME_SH_ARCHIVE_SHA256。"
      return 1
    fi
  fi
  expected="${expected,,}"
  effective_email="${EMAIL:-$(default_acme_email)}"
  tmp_dir="$(mktemp -d)"
  archive="${tmp_dir}/acme.sh-${ACME_SH_VERSION}.tar.gz"
  yellow "正在安装经固定 SHA256 校验的 acme.sh ${ACME_SH_VERSION}..."
  if ! curl_fsSL "https://codeload.github.com/acmesh-official/acme.sh/tar.gz/refs/tags/${ACME_SH_VERSION}" -o "$archive" \
    || ! verify_sha256 "$archive" "$expected" "acme.sh ${ACME_SH_VERSION}" \
    || ! tar -xzf "$archive" --no-same-owner --no-same-permissions -C "$tmp_dir"; then
    rm -rf -- "$tmp_dir"
    return 1
  fi
  extracted="${tmp_dir}/acme.sh-${ACME_SH_VERSION}"
  if [[ ! -f "${extracted}/acme.sh" || -L "${extracted}/acme.sh" ]]; then
    rm -rf -- "$tmp_dir"
    red "acme.sh 发布包结构不符合预期。"
    return 1
  fi
  chmod 0755 "${extracted}/acme.sh"
  if ! (
    cd "$extracted"
    ./acme.sh --install --force -m "$effective_email"
  ); then
    rm -rf -- "$tmp_dir"
    red "acme.sh 安装脚本执行失败。"
    return 1
  fi
  rm -rf -- "$tmp_dir"

  if [[ ! -x "$ACME_SH" ]]; then
    red "acme.sh 安装失败：未找到 ${ACME_SH}"
    return 1
  fi
  ACME_BINARY_VERIFIED="1"
}

cert_files_exist() {
  [[ -s "$SSL_DIR/fullchain.cer" && -s "$SSL_DIR/private.key" ]]
}

cert_matches_domain() {
  if ! cert_files_exist; then
    return 1
  fi

  openssl x509 -in "$SSL_DIR/fullchain.cer" -noout -ext subjectAltName 2>/dev/null \
    | grep -Eqi "(^|[,[:space:]])DNS:${DOMAIN//./\\.}([,[:space:]]|$)"
}

cert_is_currently_valid() {
  if ! cert_files_exist; then
    return 1
  fi

  openssl x509 -checkend 2592000 -noout -in "$SSL_DIR/fullchain.cer" >/dev/null 2>&1
}

cert_pair_is_usable() {
  local cert_file="$1" key_file="$2" cert_pub key_pub

  [[ -s "$cert_file" && -s "$key_file" ]] || return 1
  openssl x509 -checkend 0 -noout -in "$cert_file" >/dev/null 2>&1 || return 1
  openssl x509 -in "$cert_file" -noout -ext subjectAltName 2>/dev/null \
    | grep -Eqi "(^|[,[:space:]])DNS:${DOMAIN//./\\.}([,[:space:]]|$)" || return 1

  cert_pub="$(openssl x509 -in "$cert_file" -pubkey -noout 2>/dev/null \
    | openssl pkey -pubin -outform der 2>/dev/null \
    | openssl dgst -sha256 -r 2>/dev/null \
    | awk '{print $1}')"
  key_pub="$(openssl pkey -in "$key_file" -pubout -outform der 2>/dev/null \
    | openssl dgst -sha256 -r 2>/dev/null \
    | awk '{print $1}')"

  [[ -n "$cert_pub" && "$cert_pub" == "$key_pub" ]]
}

apply_ssl_key_permissions() {
  [[ -d "$SSL_DIR" ]] || return 0
  if acct_group_exists "$SUB_SERVICE_GROUP"; then
    chown "root:${SUB_SERVICE_GROUP}" "$SSL_DIR" 2>/dev/null || true
    chmod 0750 "$SSL_DIR" 2>/dev/null || true
    if [[ -f "$SSL_DIR/fullchain.cer" ]]; then
      chown "root:${SUB_SERVICE_GROUP}" "$SSL_DIR/fullchain.cer" 2>/dev/null || true
      chmod 0644 "$SSL_DIR/fullchain.cer" 2>/dev/null || true
    fi
    if [[ -f "$SSL_DIR/private.key" ]]; then
      chown "root:${SUB_SERVICE_GROUP}" "$SSL_DIR/private.key" 2>/dev/null || true
      chmod 0640 "$SSL_DIR/private.key" 2>/dev/null || true
    fi
  else
    chmod 0755 "$SSL_DIR" 2>/dev/null || true
    [[ -f "$SSL_DIR/fullchain.cer" ]] && chmod 0644 "$SSL_DIR/fullchain.cer" 2>/dev/null || true
    [[ -f "$SSL_DIR/private.key" ]] && chmod 0600 "$SSL_DIR/private.key" 2>/dev/null || true
  fi
}

install_cert_pair() {
  local cert_file="$1" key_file="$2"

  cert_pair_is_usable "$cert_file" "$key_file" || return 1
  openssl x509 -checkend 2592000 -noout -in "$cert_file" >/dev/null 2>&1 || return 1
  mkdir -p "$SSL_DIR"
  if [[ "$(readlink -f "$cert_file" 2>/dev/null || true)" != "$(readlink -f "$SSL_DIR/fullchain.cer" 2>/dev/null || true)" ]]; then
    install -m 0644 "$cert_file" "$SSL_DIR/fullchain.cer"
  fi
  if [[ "$(readlink -f "$key_file" 2>/dev/null || true)" != "$(readlink -f "$SSL_DIR/private.key" 2>/dev/null || true)" ]]; then
    install -m 0600 "$key_file" "$SSL_DIR/private.key"
  fi
  apply_ssl_key_permissions
  cert_matches_domain && cert_is_currently_valid
}

default_acme_email() {
  printf 'admin@%s' "$DOMAIN"
}

normalize_ip_list() {
  python3 -c '
import ipaddress
import sys

seen = set()
for line in sys.stdin:
    value = line.strip().split("%", 1)[0]
    if not value:
        continue
    try:
        normalized = str(ipaddress.ip_address(value))
    except ValueError:
        continue
    if normalized not in seen:
        print(normalized)
        seen.add(normalized)
'
}

resolve_domain_ips() {
  local family="$1" domain="$2"

  python3 - "$family" "$domain" <<'PY'
import ipaddress
import socket
import sys

family = socket.AF_INET6 if sys.argv[1] == "6" else socket.AF_INET
domain = sys.argv[2]
seen = set()

try:
    infos = socket.getaddrinfo(domain, None, family, socket.SOCK_STREAM)
except socket.gaierror:
    sys.exit(0)

for info in infos:
    addr = info[4][0].split("%", 1)[0]
    try:
        normalized = str(ipaddress.ip_address(addr))
    except ValueError:
        continue
    if normalized not in seen:
        print(normalized)
        seen.add(normalized)
PY
}

is_global_ipv4() {
  local value="$1"
  local a b c d extra octet na nb nc nd

  # Do not depend on Python here.  The chain menu is intentionally usable on
  # minimal VPS images where python3 has not been installed yet.
  IFS=. read -r a b c d extra <<< "$value"
  [[ -n "$a" && -n "$b" && -n "$c" && -n "$d" && -z "${extra:-}" ]] || return 1
  for octet in "$a" "$b" "$c" "$d"; do
    [[ "$octet" =~ ^[0-9]{1,3}$ ]] || return 1
    (( 10#$octet <= 255 )) || return 1
  done

  na=$((10#$a))
  nb=$((10#$b))
  nc=$((10#$c))
  nd=$((10#$d))

  # Reject loopback, private, link-local, CGNAT, documentation, benchmark,
  # multicast and other non-public ranges.  This mirrors the purpose of the
  # old ipaddress.is_global check without requiring an interpreter.
  (( na != 0 && na != 10 && na != 127 && na < 224 )) || return 1
  if (( na == 100 && nb >= 64 && nb <= 127 )); then return 1; fi
  if (( na == 169 && nb == 254 )); then return 1; fi
  if (( na == 172 && nb >= 16 && nb <= 31 )); then return 1; fi
  if (( na == 192 && nb == 168 )); then return 1; fi
  if (( na == 192 && nb == 0 && nc == 0 )); then return 1; fi
  if (( na == 192 && nb == 0 && nc == 2 )); then return 1; fi
  if (( na == 198 && (nb == 18 || nb == 19) )); then return 1; fi
  if (( na == 198 && nb == 51 && nc == 100 )); then return 1; fi
  if (( na == 203 && nb == 0 && nc == 113 )); then return 1; fi
  if (( na == 192 && nb == 88 && nc == 99 )); then return 1; fi
  if (( na == 255 && nb == 255 && nc == 255 && nd == 255 )); then return 1; fi
  return 0
}

detect_public_ipv4() {
  local ip url route_ip
  local -a urls=(
    "https://api.ipify.org" \
    "https://ipv4.icanhazip.com" \
    "https://ifconfig.me/ip" \
    "https://checkip.amazonaws.com" \
    "https://ifconfig.co/ip"
  )

  # First try external reflectors.  Different providers or firewalls block
  # different services, so one failed endpoint must not end detection.
  for url in "${urls[@]}"; do
    if command -v curl >/dev/null 2>&1; then
      ip="$(curl -4 -fsS --connect-timeout 5 --max-time 10 "$url" 2>/dev/null | tr -d '[:space:]' || true)"
    elif command -v wget >/dev/null 2>&1; then
      ip="$(wget -qO- -T 10 "$url" 2>/dev/null | tr -d '[:space:]' || true)"
    else
      ip=""
    fi
    if [[ -n "$ip" ]] && is_global_ipv4 "$ip"; then
      printf '%s\n' "$ip"
      return 0
    fi
  done

  # Some VPS providers block public-IP APIs, while the address is still
  # visible on the local route/interface.  Prefer the route source because it
  # is the address selected for outbound IPv4 traffic, then inspect global
  # interface addresses.  These fallbacks also work without python3.
  if command -v ip >/dev/null 2>&1; then
    route_ip="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '
      { for (i = 1; i < NF; i++) if ($i == "src") { print $(i + 1); exit } }
    ' | tr -d '[:space:]' || true)"
    if [[ -n "$route_ip" ]] && is_global_ipv4 "$route_ip"; then
      printf '%s\n' "$route_ip"
      return 0
    fi

    while IFS= read -r ip; do
      [[ -n "$ip" ]] || continue
      if is_global_ipv4 "$ip"; then
        printf '%s\n' "$ip"
        return 0
      fi
    done < <(ip -4 -o addr show scope global 2>/dev/null | awk '{split($4, a, "/"); print a[1]}')
  fi

  if command -v hostname >/dev/null 2>&1; then
    for ip in $(hostname -I 2>/dev/null || true); do
      if is_global_ipv4 "$ip"; then
        printf '%s\n' "$ip"
        return 0
      fi
    done
  fi

  return 1
}

preferred_direct_server_addr() {
  local a_records ipv4

  if [[ -n "${DIRECT_SERVER_ADDR:-}" ]]; then
    printf '%s\n' "$DIRECT_SERVER_ADDR"
    return 0
  fi

  if [[ -z "${DOMAIN:-}" ]]; then
    return 1
  fi

  a_records="$(resolve_domain_ips 4 "$DOMAIN" || true)"
  if [[ -n "$a_records" ]]; then
    DIRECT_SERVER_ADDR="$DOMAIN"
    printf '%s\n' "$DIRECT_SERVER_ADDR"
    return 0
  fi

  if ipv4="$(detect_public_ipv4)"; then
    DIRECT_SERVER_ADDR="$ipv4"
  else
    DIRECT_SERVER_ADDR="$DOMAIN"
  fi

  printf '%s\n' "$DIRECT_SERVER_ADDR"
}

local_global_ipv6_addresses() {
  command -v ip >/dev/null 2>&1 || return 0
  ip -o -6 addr show scope global 2>/dev/null \
    | awk '{split($4, a, "/"); print a[1]}' \
    | normalize_ip_list
}

print_indented_lines() {
  local prefix="$1"
  while IFS= read -r line; do
    [[ -n "$line" ]] && printf '%s%s\n' "$prefix" "$line"
  done
}

prepare_acme_http01() {
  local a_records aaaa_records local_v6 ip matched=0

  ACME_HTTP01_HAS_AAAA="0"
  ACME_STANDALONE_LISTEN_ARGS=()

  a_records="$(resolve_domain_ips 4 "$DOMAIN" || true)"
  aaaa_records="$(resolve_domain_ips 6 "$DOMAIN" || true)"

  if [[ -z "$a_records" && -z "$aaaa_records" ]]; then
    red "域名 ${DOMAIN} 没有解析到 A 或 AAAA 记录，无法进行 HTTP-01 验证。"
    return 1
  fi

  if [[ -z "$aaaa_records" ]]; then
    return 0
  fi

  ACME_HTTP01_HAS_AAAA="1"
  ACME_STANDALONE_LISTEN_ARGS=(--listen-v6)
  yellow "检测到 ${DOMAIN} 存在 AAAA 记录，Let's Encrypt 可能优先通过 IPv6 验证。"
  printf '%s\n' "$aaaa_records" | print_indented_lines "AAAA: "

  local_v6="$(local_global_ipv6_addresses || true)"
  if [[ -z "$local_v6" ]]; then
    red "当前 VPS 未检测到全局 IPv6，但域名存在 AAAA 记录。"
    red "请先删除/暂停 AAAA 记录，或给 VPS 正确配置 IPv6 并放行 TCP 80 后再申请证书。"
    return 1
  fi

  while IFS= read -r ip; do
    if grep -Fxiq "$ip" <<< "$local_v6"; then
      matched=1
      break
    fi
  done <<< "$aaaa_records"

  if [[ "$matched" != "1" ]]; then
    red "域名 AAAA 记录没有指向当前 VPS 的任一全局 IPv6。"
    printf '%s\n' "$aaaa_records" | print_indented_lines "DNS AAAA: "
    printf '%s\n' "$local_v6" | print_indented_lines "本机 IPv6: "
    red "请把 AAAA 改到当前 VPS IPv6，或临时删除 AAAA 后再申请证书。"
    return 1
  fi

  yellow "acme.sh 将使用 --listen-v6；请确认云安全组和系统防火墙已放行 TCP 80/IPv6。"
}

print_acme_http01_failure_hint() {
  if [[ "${ACME_HTTP01_HAS_AAAA:-0}" == "1" ]]; then
    red "本次域名存在 AAAA 记录。若日志仍出现 IPv6 Connection refused，请检查："
    red "1. 云厂商安全组是否放行 TCP 80 的 IPv6 入站"
    red "2. VPS 系统防火墙是否放行 TCP 80/IPv6"
    red "3. AAAA 是否指向当前 VPS 的 IPv6；不使用 IPv6 时请删除 AAAA 后重试"
  fi
}

write_cert_reload_hook() {
  # acme.sh runs this hook standalone, so it must not depend on functions from
  # the installer. Also re-applies private.key group permissions so unprivileged
  # SUB_SERVICE can read renewed certificates without crashing.
  install -d -m 0755 "$(dirname "$CERT_RELOAD_HOOK")"
  cat > "$CERT_RELOAD_HOOK" <<EOF
#!${BASH_BIN:-/bin/bash}
set -euo pipefail

if getent group "${SUB_SERVICE_GROUP}" >/dev/null 2>&1; then
  chown "root:${SUB_SERVICE_GROUP}" "${SSL_DIR}" "${SSL_DIR}/fullchain.cer" "${SSL_DIR}/private.key" 2>/dev/null || true
  chmod 0750 "${SSL_DIR}" 2>/dev/null || true
  chmod 0644 "${SSL_DIR}/fullchain.cer" 2>/dev/null || true
  chmod 0640 "${SSL_DIR}/private.key" 2>/dev/null || true
else
  chmod 0600 "${SSL_DIR}/private.key" 2>/dev/null || true
fi

hook_reload_or_restart() {
  local name="\$1"
  if [[ -d /run/systemd/system ]] && command -v systemctl >/dev/null 2>&1; then
    systemctl try-reload-or-restart "\$name" >/dev/null 2>&1 || true
  elif command -v rc-service >/dev/null 2>&1; then
    rc-service "\${name%.service}" status >/dev/null 2>&1 && \
      rc-service "\${name%.service}" restart >/dev/null 2>&1 || true
  elif command -v service >/dev/null 2>&1; then
    service "\${name%.service}" status >/dev/null 2>&1 && \
      service "\${name%.service}" restart >/dev/null 2>&1 || true
  fi
}

hook_try_restart() {
  local name="\$1"
  if [[ -d /run/systemd/system ]] && command -v systemctl >/dev/null 2>&1; then
    systemctl try-restart "\$name" >/dev/null 2>&1 || true
  elif command -v rc-service >/dev/null 2>&1; then
    rc-service "\${name%.service}" status >/dev/null 2>&1 && \
      rc-service "\${name%.service}" restart >/dev/null 2>&1 || true
  elif command -v service >/dev/null 2>&1; then
    service "\${name%.service}" status >/dev/null 2>&1 && \
      service "\${name%.service}" restart >/dev/null 2>&1 || true
  fi
}

hook_reload_or_restart nginx.service
hook_try_restart ${SING_BOX_SERVICE}
hook_try_restart ${SUB_SERVICE}
EOF
  chmod 0755 "$CERT_RELOAD_HOOK"
}

install_cert_from_acme_cache() {
  if [[ ! -x "$ACME_SH" ]]; then
    return 1
  fi

  write_cert_reload_hook
  "$ACME_SH" --install-cert -d "$DOMAIN" --ecc \
    --fullchain-file "$SSL_DIR/fullchain.cer" \
    --key-file "$SSL_DIR/private.key" \
    --reloadcmd "$CERT_RELOAD_HOOK" >/dev/null 2>&1 || return 1

  apply_ssl_key_permissions
  cert_pair_is_usable "$SSL_DIR/fullchain.cer" "$SSL_DIR/private.key" && cert_is_currently_valid
}

restore_cert_from_known_locations() {
  local cert key
  local dirs=(
    "$SSL_DIR"
    "/root/.acme.sh/${DOMAIN}_ecc"
    "/root/.acme.sh/${DOMAIN}"
  )
  local dir

  for dir in "${dirs[@]}"; do
    [[ -d "$dir" ]] || continue
    for key in "$dir/private.key" "$dir/${DOMAIN}.key"; do
      cert="$dir/fullchain.cer"
      if install_cert_pair "$cert" "$key"; then
        green "已复用本机已有证书：${cert}"
        return 0
      fi
    done
  done

  if [[ -d "$BACKUP_ROOT" ]]; then
    while IFS= read -r cert; do
      key="$(dirname "$cert")/private.key"
      if install_cert_pair "$cert" "$key"; then
        green "已从脚本备份中恢复证书：${cert}"
        return 0
      fi
    done < <(find "$BACKUP_ROOT" -type f -path "*/etc/ssl/${APP_NAME}/fullchain.cer" 2>/dev/null | sort -r)
  fi

  return 1
}

issue_cert() {
  local pre_hook post_hook
  mkdir -p "$SSL_DIR"

  if cert_pair_is_usable "$SSL_DIR/fullchain.cer" "$SSL_DIR/private.key" && cert_is_currently_valid; then
    green "检测到当前域名已有可用证书，跳过重新申请。"
    yellow "如需强制更新证书，请使用菜单 4。"
    write_cert_reload_hook
    apply_ssl_key_permissions
    return 0
  fi

  if restore_cert_from_known_locations; then
    write_cert_reload_hook
    return 0
  fi

  if install_cert_from_acme_cache; then
    green "已从 acme.sh 缓存恢复证书，无需重新下单。"
    return 0
  fi

  ensure_dual_stack_ipv6_bind
  stop_web_services_for_acme

  if port_in_use 80; then
    red "申请证书前检测到 80 端口被占用"
    show_port_usage 80
    restore_web_services_after_acme || return 1
    return 1
  fi

  if ! prepare_acme_http01; then
    restore_web_services_after_acme || return 1
    return 1
  fi

  # Register pre/post hooks so unattended 60-day acme.sh --cron renewals never
  # collide with Nginx listening on TCP/80.
  pre_hook="systemctl stop nginx >/dev/null 2>&1 || true"
  post_hook="systemctl start nginx >/dev/null 2>&1 || true"

  "$ACME_SH" --set-default-ca --server letsencrypt || true
  if ! "$ACME_SH" --issue -d "$DOMAIN" --standalone "${ACME_STANDALONE_LISTEN_ARGS[@]}" \
    --pre-hook "$pre_hook" --post-hook "$post_hook" --keylength ec-256 --force; then
    yellow "证书申请失败，正在尝试复用 acme.sh 缓存或脚本备份中的旧证书。"
    if install_cert_from_acme_cache || restore_cert_from_known_locations; then
      green "已恢复可用证书，继续安装。"
      restore_web_services_after_acme || return 1
      return 0
    fi
    print_acme_http01_failure_hint
    red "证书申请失败且未找到可复用证书。"
    red "如果是 Let's Encrypt exact set 限流，请等提示的 retry after 时间之后再重试，或临时换一个子域名。"
    restore_web_services_after_acme || return 1
    return 1
  fi

  write_cert_reload_hook
  if ! "$ACME_SH" --install-cert -d "$DOMAIN" --ecc \
    --fullchain-file "$SSL_DIR/fullchain.cer" \
    --key-file "$SSL_DIR/private.key" \
    --reloadcmd "$CERT_RELOAD_HOOK"; then
    yellow "证书安装到 ${SSL_DIR} 失败，尝试复用本机已有证书。"
    if ! restore_cert_from_known_locations; then
      restore_web_services_after_acme || return 1
      return 1
    fi
  fi

  apply_ssl_key_permissions
  if ! cert_pair_is_usable "$SSL_DIR/fullchain.cer" "$SSL_DIR/private.key" || ! cert_is_currently_valid; then
    restore_web_services_after_acme || return 1
    return 1
  fi
  restore_web_services_after_acme
}

cleanup_generated_nginx_files() {
  rm -f "$NGINX_CFG" "$NGINX_REALIP_CFG"
}

write_fake_site() {
  install -d -m 0755 "$WEB_ROOT"
  cat > "${WEB_ROOT}/index.html" <<EOF
<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width,initial-scale=1">
  <title>${DOMAIN}</title>
  <style>
    body{font-family:system-ui,-apple-system,Segoe UI,Roboto,Arial,sans-serif;background:#f8fafc;color:#0f172a;margin:0}
    main{max-width:640px;margin:14vh auto;background:#fff;padding:36px;border-radius:14px;box-shadow:0 8px 24px rgba(15,23,42,.06)}
    h1{margin:0 0 12px;font-size:24px;font-weight:600}
    p{color:#475569;line-height:1.7;margin:0}
  </style>
</head>
<body>
  <main>
    <h1>${DOMAIN}</h1>
    <p>Service online. Static documentation endpoint.</p>
  </main>
</body>
</html>
EOF
  chmod 0644 "${WEB_ROOT}/index.html"
}

nginx_supports_ssl_reject_handshake() {
  local tmp_cfg rc=0

  tmp_cfg="$(mktemp)"
  cat > "$tmp_cfg" <<EOF
error_log /dev/null;
pid ${tmp_cfg}.pid;
events {}
http {
    server {
        listen 127.0.0.1:1 ssl;
        ssl_reject_handshake on;
    }
}
EOF
  if nginx -t -c "$tmp_cfg" >/dev/null 2>&1; then
    rc=0
  else
    rc=$?
  fi
  rm -f -- "$tmp_cfg" "${tmp_cfg}.pid"
  return "$rc"
}

nginx_supports_http2_directive() {
  local tmp_cfg rc=0

  tmp_cfg="$(mktemp)"
  cat > "$tmp_cfg" <<EOF
error_log /dev/null;
pid ${tmp_cfg}.pid;
events {}
http {
    server {
        listen 127.0.0.1:1 ssl;
        http2 on;
        ssl_reject_handshake on;
    }
}
EOF
  if nginx -t -c "$tmp_cfg" >/dev/null 2>&1; then
    rc=0
  else
    rc=$?
  fi
  rm -f -- "$tmp_cfg" "${tmp_cfg}.pid"
  return "$rc"
}

write_nginx_fake_conf() {
  local listen_v6_line="" listen_ssl_line="listen 127.0.0.1:${TARGET_PORT} ssl http2;" http2_line=""
  mkdir -p /etc/nginx/conf.d
  rm -f /etc/nginx/sites-enabled/default /etc/nginx/conf.d/default.conf 2>/dev/null || true

  if ipv6_stack_available; then
    listen_v6_line="    listen [::]:80;"
  fi
  if nginx_supports_http2_directive; then
    listen_ssl_line="listen 127.0.0.1:${TARGET_PORT} ssl;"
    http2_line="    http2 on;"
  fi

  cat > "$NGINX_CFG" <<EOF
server {
    listen 80;
${listen_v6_line}
    server_name ${DOMAIN};
    server_tokens off;

    location ^~ /.well-known/acme-challenge/ {
        root ${WEB_ROOT};
    }

    location / {
        return 301 https://${DOMAIN}\$request_uri;
    }
}
EOF

  if nginx_supports_ssl_reject_handshake; then
    cat >> "$NGINX_CFG" <<EOF
server {
    listen 127.0.0.1:${TARGET_PORT} ssl default_server;
    ssl_reject_handshake on;
    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_session_timeout 1h;
    ssl_session_cache shared:vxrs_ssl:10m;
}
EOF
  else
    yellow "当前 nginx 不支持 ssl_reject_handshake，已跳过默认 TLS 拒绝握手兼容块。"
  fi

  cat >> "$NGINX_CFG" <<EOF
server {
    ${listen_ssl_line}
${http2_line}
    server_name ${DOMAIN};
    server_tokens off;

    ssl_certificate     ${SSL_DIR}/fullchain.cer;
    ssl_certificate_key ${SSL_DIR}/private.key;
    ssl_protocols TLSv1.2 TLSv1.3;

    root ${WEB_ROOT};
    index index.html;

    location / {
        try_files \$uri \$uri/ /index.html;
    }
}
EOF

  nginx -t
  svc_enable nginx >/dev/null 2>&1 || true
  svc_restart nginx
}

write_nginx_realip_conf() {
  rm -f "$NGINX_REALIP_CFG"
}

strip_nginx_proxy_protocol_for_target_port() {
  local file

  while IFS= read -r file; do
    [[ -f "$file" ]] || continue
    TARGET_PORT_ENV="$TARGET_PORT" python3 - "$file" <<'PY'
import os
import pathlib
import re
import sys

path = pathlib.Path(sys.argv[1])
target_port = os.environ["TARGET_PORT_ENV"]
text = path.read_text(encoding="utf-8")
out = []
changed = False

for line in text.splitlines(True):
    if re.match(r'^\s*#', line):
        out.append(line)
        continue

    m = re.match(r'^(\s*)listen\s+([^;]*?)\s*;(\s*(?:#.*)?)\r?\n?$', line)
    if not m:
        out.append(line)
        continue

    indent, inner, trailing = m.groups()
    if f"127.0.0.1:{target_port}" not in inner and f"localhost:{target_port}" not in inner:
        out.append(line)
        continue

    parts = [part for part in inner.split() if part != "proxy_protocol"]
    new_line = f"{indent}listen {' '.join(parts)};{trailing}"
    if line.endswith("\n"):
        new_line += "\n"
    out.append(new_line)
    changed = changed or (new_line != line)

if changed:
    path.write_text("".join(out), encoding="utf-8")
PY
  done < <(list_active_nginx_files)
}

migrate_existing_nginx_to_target_port() {
  local changed=0 file

  write_nginx_realip_conf

  if nginx_active_config_has_target_port 1 && ! nginx_active_config_has_443; then
    yellow "检测到 Nginx 已监听在 127.0.0.1:${TARGET_PORT}，跳过重复迁移"
    cleanup_generated_nginx_files
    write_nginx_realip_conf
    strip_nginx_proxy_protocol_for_target_port
    nginx -t
    svc_enable nginx >/dev/null 2>&1 || true
    svc_restart nginx
    return 0
  fi

  while IFS= read -r file; do
    [[ -f "$file" ]] || continue

    if ! sed 's/#.*//' "$file" | grep -Eq '^[[:space:]]*listen[[:space:]].*(^|[^0-9])443([[:space:];]|$)'; then
      continue
    fi

    TARGET_PORT_ENV="$TARGET_PORT" APP_NAME_ENV="$APP_NAME" python3 - "$file" <<'PY'
import os
import pathlib
import re
import sys

path = pathlib.Path(sys.argv[1])
target_port = sys.argv[2] if len(sys.argv) > 2 else os.environ["TARGET_PORT_ENV"]
app_name = os.environ["APP_NAME_ENV"]

text = path.read_text(encoding="utf-8")
out = []
changed = False
strip_opts = {"default_server", "proxy_protocol", "reuseport", "deferred", "ipv6only=on", "ipv6only=off"}

for line in text.splitlines(True):
    if re.match(r'^\s*#', line):
        out.append(line)
        continue

    m = re.match(r'^(\s*)listen\s+([^;]*?)\s*;(\s*(?:#.*)?)\r?\n?$', line)
    if not m:
        out.append(line)
        continue

    indent, inner, trailing = m.groups()
    if not re.search(r'(^|[\s:])443($|[\s])', inner):
        out.append(line)
        continue

    parts = inner.split()
    # Comment out IPv6-only or QUIC/UDP 443 listeners (REALITY TCP handshake uses 127.0.0.1:TARGET_PORT).
    if any(p.startswith("[::]:443") for p in parts) or "quic" in parts or "udp" in parts:
        suffix = "\n" if line.endswith("\n") else ""
        out.append(f"{indent}# migrated by {app_name}: {line.lstrip().rstrip()}{suffix}")
        changed = True
        continue

    new_parts = []
    replaced = False

    for part in parts:
        if not replaced and (part == '443' or part == '*:443' or part.endswith(':443')):
            replaced = True
            continue
        if part in strip_opts or part.startswith("fastopen="):
            continue
        new_parts.append(part)

    if not replaced:
        out.append(line)
        continue

    new_line = f"{indent}listen 127.0.0.1:{target_port}"
    if new_parts:
        new_line += " " + " ".join(new_parts)
    new_line += f";{trailing}"
    if line.endswith("\n"):
        new_line += "\n"

    out.append(new_line)
    changed = True

if changed:
    path.write_text("".join(out), encoding="utf-8")
PY
  done < <(list_active_nginx_files)

  if nginx_active_config_has_target_port 1; then
    changed=1
  fi

  if [[ $changed -ne 1 ]]; then
    if nginx_active_config_has_target_port 1; then
      yellow "检测到 Nginx 已监听在 127.0.0.1:${TARGET_PORT}，跳过重复迁移"
    else
      red "未检测到可迁移的 Nginx 443 配置"
      return 1
    fi
  fi

  cleanup_generated_nginx_files
  write_nginx_realip_conf
  strip_nginx_proxy_protocol_for_target_port

  nginx -t
  svc_enable nginx >/dev/null 2>&1 || true
  svc_restart nginx
}

generate_keys_and_ids() {
  UUID="$(cat /proc/sys/kernel/random/uuid)"
  XHTTP_PATH=""
  SHORT_ID="$(openssl rand -hex 8)"

  local bin keys
  bin="$(sing_box_cmd 2>/dev/null || true)"
  if [[ -z "$bin" ]]; then
    install_sing_box
    bin="$(sing_box_cmd 2>/dev/null || true)"
  fi

  keys="$("$bin" generate reality-keypair)"
  PRIVATE_KEY="$(awk -F: 'tolower($1) ~ /private/ {v=$2; sub(/^[ \t]+/, "", v); sub(/[ \t]+$/, "", v); print v; exit}' <<<"$keys")"
  PUBLIC_KEY="$(awk -F: 'tolower($1) ~ /public/ {v=$2; sub(/^[ \t]+/, "", v); sub(/[ \t]+$/, "", v); print v; exit}' <<<"$keys")"

  if [[ -z "$PRIVATE_KEY" || -z "$PUBLIC_KEY" ]]; then
    red "sing-box reality-keypair 生成失败"
    echo "$keys"
    exit 1
  fi
}

disable_legacy_protocol_services() {
  svc_disable_now xray "$HY2_SERVICE" "$MIHOMO_ANYTLS_SERVICE" "$MIHOMO_SS2022_SERVICE" >/dev/null 2>&1 || true
}

sing_box_has_enabled_inbound() {
  [[ -n "${UUID:-}" && -n "${PRIVATE_KEY:-}" && -n "${PUBLIC_KEY:-}" && -n "${SHORT_ID:-}" ]] && return 0
  has_chain_vless_install && return 0
  [[ "${HY2_ENABLED:-0}" == "1" && -n "${HY2_PORT:-}" && -n "${HY2_PASSWORD:-}" ]] && return 0
  [[ "${ANYTLS_ENABLED:-0}" == "1" && -n "${ANYTLS_PORT:-}" && -n "${ANYTLS_PASSWORD:-}" ]] && return 0
  [[ "${SS2022_ENABLED:-0}" == "1" && -n "${SS2022_PORT:-}" && -n "${SS2022_PASSWORD:-}" ]] && return 0
  [[ "${ARGO_ENABLED:-0}" == "1" && -n "${ARGO_LOCAL_PORT:-}" && -n "${ARGO_UUID:-}" && -n "${ARGO_WS_PATH:-}" ]] && return 0
  return 1
}

write_sing_box_service() {
  svc_require_units || return 1
  local porthop_directives=""
  if [[ "${HY2_ENABLED:-0}" == "1" && -n "${HY2_PORT_RANGE:-}" ]]; then
    [[ -x "$HY2_PORTHOP_ADD" && -x "$HY2_PORTHOP_DEL" ]] || {
      red "HY2 端口跳跃 helper 缺失，拒绝写入不可恢复的服务配置。"
      return 1
    }
    porthop_directives="ExecStartPre=+${HY2_PORTHOP_ADD}
ExecStopPost=+${HY2_PORTHOP_DEL}"
  fi
  cat > "${UNIT_DIR}/${SING_BOX_SERVICE}" <<EOF
[Unit]
Description=${APP_NAME} sing-box service
Documentation=https://sing-box.sagernet.org
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
${porthop_directives}
ExecStart=${SING_BOX_BIN} run -c ${SING_BOX_CFG}
Restart=on-failure
RestartSec=5s
UMask=0077
LimitNOFILE=262144
TasksMax=4096
NoNewPrivileges=true
PrivateTmp=true
PrivateDevices=true
ProtectHome=true
ProtectSystem=strict
ProtectControlGroups=true
ProtectKernelModules=true
ProtectKernelTunables=true
ProtectKernelLogs=true
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
AmbientCapabilities=CAP_NET_BIND_SERVICE
LockPersonality=true
MemoryDenyWriteExecute=true
RestrictRealtime=true
RestrictSUIDSGID=true
RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6 AF_NETLINK
SystemCallArchitectures=native

[Install]
WantedBy=multi-user.target
EOF
}

sing_box_config_jq_program() {
  # The sing-box configuration is one jq program.  Keeping it in a dedicated
  # function lets write_sing_box_config() stay a short assembly step and makes
  # the program readable on its own.
  #
  # Quoted heredoc: the program contains jq variables such as $uuid and must
  # not be touched by the shell.
  cat <<'JQ_PROGRAM'
[
  (if $uuid != "" and $private_key != "" and $public_key != "" and $short_id != "" then
    {
      "type": "vless",
      "tag": "vless-tcp-reality-in",
      "listen": $public_listen,
      "listen_port": 443,
      "users": ([
        ({
          "name": "vless",
          "uuid": $uuid
        } + (if $vless_flow != "" then {"flow": $vless_flow} else {} end))
      ] + $vpngate_vless_users),
      "tls": {
        "enabled": true,
        "server_name": $vless_sni,
        "reality": {
          "enabled": true,
          "handshake": {
            "server": $vless_handshake_server,
            "server_port": ($vless_handshake_port | tonumber)
          },
          "private_key": $private_key,
          "short_id": [
            $short_id
          ]
        }
      }
    }
  else empty end),
  (if $hy2_enabled == "1" and $hy2_port != "" and $hy2_password != "" then
    ({
      "type": "hysteria2",
      "tag": "hy2-in",
      "listen": $public_listen,
      "listen_port": ($hy2_port | tonumber),
      "users": ([
        {
          "name": "hy2",
          "password": $hy2_password
        }
      ] + $vpngate_hy2_users),
      "tls": {
        "enabled": true,
        "server_name": $hy2_tls_sni,
        "alpn": [
          "h3"
        ],
        "certificate_path": $cert_path,
        "key_path": $key_path
      }
    } + (if $hy2_masquerade != "" then { "masquerade": $hy2_masquerade } else {} end)
      + (if $hy2_obfs_enabled == "1" and $hy2_obfs_password != "" then
      {
        "obfs": {
          "type": "salamander",
          "password": $hy2_obfs_password
        }
      }
    else {} end))
  else empty end),
  (if $anytls_enabled == "1" and $anytls_port != "" and $anytls_password != "" then
    {
      "type": "anytls",
      "tag": "anytls-in",
      "listen": $public_listen,
      "listen_port": ($anytls_port | tonumber),
      "users": ([
        {
          "name": "anytls",
          "password": $anytls_password
        }
      ] + $vpngate_anytls_users),
      "tls": {
        "enabled": true,
        "server_name": $anytls_tls_sni,
        "certificate_path": $cert_path,
        "key_path": $key_path
      }
    }
  else empty end),
  (if $ss2022_enabled == "1" and $ss2022_port != "" and $ss2022_cipher != "" and $ss2022_password != "" then
    ({
      "type": "shadowsocks",
      "tag": "ss2022-in",
      "listen": $public_listen,
      "listen_port": ($ss2022_port | tonumber),
      "method": $ss2022_cipher,
      "password": $ss2022_password
    } + (if ($ss2022_cipher == "2022-blake3-aes-128-gcm" or $ss2022_cipher == "2022-blake3-aes-256-gcm")
         and $ss2022_origin_user != "" and $ss2022_origin_password != "" then
      {
        "users": ([{
          "name": $ss2022_origin_user,
          "password": $ss2022_origin_password
        }] + $vpngate_ss2022_users)
      }
    else {} end))
  else empty end),
  (if $argo_enabled == "1" and $argo_local_port != "" and $argo_uuid != "" and $argo_ws_path != "" then
    {
      "type": "vless",
      "tag": "argo-vless-ws-in",
      "listen": "127.0.0.1",
      "listen_port": ($argo_local_port | tonumber),
      "users": ([
        {
          "name": "argo",
          "uuid": $argo_uuid
        }
      ] + $vpngate_argo_users),
      "transport": {
        "type": "ws",
        "path": $argo_ws_path
      }
    }
  else empty end)
] as $base_inbounds
| ($base_inbounds + ($chain_profiles | map({
    "type": "vless",
    "tag": ("vless-chain-" + (.listen_port | tostring) + "-in"),
    "listen": $public_listen,
    "listen_port": .listen_port,
    "users": [
      {
        "name": ("chain-" + (.listen_port | tostring)),
        "uuid": .uuid,
        "flow": .flow
      }
    ],
    "tls": {
      "enabled": true,
      "server_name": .sni,
      "reality": {
        "enabled": true,
        "handshake": {
          "server": .handshake_server,
          "server_port": .handshake_port
        },
        "private_key": .private_key,
        "short_id": [
          .short_id
        ]
      }
    }
  }))) as $inbounds
| if ($inbounds | length) == 0 then
    error("no sing-box inbounds enabled")
  else
    {
      "log": {
        "level": "info",
        "timestamp": true
      },
      "dns": {
        "servers": [
          {
            "type": "local",
            "tag": "local"
          }
        ]
      },
      "inbounds": $inbounds,
      "outbounds": ([
        {
          "type": "direct",
          "tag": "direct"
        }
      ] + $vpngate_outbounds + (
        $chain_profiles
        | map(select(.outbound == "socks5") | ({
            "type": "socks",
            "tag": ("vless-chain-" + (.listen_port | tostring) + "-out"),
            "server": .socks_server,
            "server_port": .socks_port,
            "version": "5"
          } + (if (.socks_username // "") != "" then {
            "username": .socks_username,
            "password": (.socks_password // "")
          } else {} end)))
      )),
      "route": ({
        "default_domain_resolver": "local",
        "final": "direct"
      } + (
        ([
          {
            "ip_is_private": true,
            "action": "reject"
          }
        ] + [if $ss2022_enabled == "1"
             and ($ss2022_cipher == "2022-blake3-aes-128-gcm" or $ss2022_cipher == "2022-blake3-aes-256-gcm")
             and $ss2022_origin_user != "" and $ss2022_origin_password != "" then
          {
            "inbound": [
              "ss2022-in"
            ],
            "auth_user": [
              $ss2022_origin_user
            ],
            "action": "route",
            "outbound": "direct"
          }
        else empty end] + $vpngate_rules + (
          $chain_profiles
          | map({
              "inbound": [
                ("vless-chain-" + (.listen_port | tostring) + "-in")
              ],
              "action": "route",
              "outbound": (if .outbound == "socks5"
                then ("vless-chain-" + (.listen_port | tostring) + "-out")
                else "direct"
                end)
            })
        )) as $rules
        | if ($rules | length) > 0 then {"rules": $rules} else {} end
      ))
    }
  end
JQ_PROGRAM
}

write_sing_box_config() {
  local public_listen tmp_cfg vpngate_front_protocol vpngate_users_json vpngate_vless_users_json vpngate_hy2_users_json vpngate_anytls_users_json vpngate_ss2022_users_json vpngate_argo_users_json vpngate_outbounds_json vpngate_rules_json chain_profiles_json jq_program hy2_masq=""

  install_sing_box || return 1
  disable_legacy_protocol_services

  if ! sing_box_has_enabled_inbound; then
    svc_disable_now "$SING_BOX_SERVICE" >/dev/null 2>&1 || true
    rm -f "$SING_BOX_CFG"
    return 0
  fi

  ensure_dual_stack_ipv6_bind
  public_listen="$(public_sing_box_listen_addr)"
  install -d -m 0755 "$SING_BOX_DIR"
  tmp_cfg="$(mktemp "${SING_BOX_DIR}/.config.json.tmp.XXXXXX")"
  chmod 0600 "$tmp_cfg"
  vpngate_front_protocol="vless"
  vpngate_users_json="[]"
  vpngate_vless_users_json="[]"
  vpngate_hy2_users_json="[]"
  vpngate_anytls_users_json="[]"
  vpngate_ss2022_users_json="[]"
  vpngate_argo_users_json="[]"
  vpngate_outbounds_json="[]"
  vpngate_rules_json="[]"
  chain_profiles_json="$(chain_profiles_json)"
  if has_vpngate_install; then
    vpngate_front_protocol="$("$VPNGATE_SCRIPT" front-protocol 2>/dev/null || printf 'vless')"
    if vpngate_front_protocol_installed "$vpngate_front_protocol"; then
      if vpngate_users_json="$("$VPNGATE_SCRIPT" emit-singbox-users --ss2022-cipher "${SS2022_CIPHER:-2022-blake3-aes-128-gcm}" 2>/dev/null)" \
        && jq -e 'type == "array"' <<<"$vpngate_users_json" >/dev/null 2>&1 \
        && vpngate_outbounds_json="$("$VPNGATE_SCRIPT" emit-singbox-outbounds 2>/dev/null)" \
        && jq -e 'type == "array"' <<<"$vpngate_outbounds_json" >/dev/null 2>&1 \
        && vpngate_rules_json="$("$VPNGATE_SCRIPT" emit-singbox-rules 2>/dev/null)" \
        && jq -e 'type == "array"' <<<"$vpngate_rules_json" >/dev/null 2>&1; then
        case "$vpngate_front_protocol" in
          hy2) vpngate_hy2_users_json="$vpngate_users_json" ;;
          anytls) vpngate_anytls_users_json="$vpngate_users_json" ;;
          ss2022) vpngate_ss2022_users_json="$vpngate_users_json" ;;
          argo) vpngate_argo_users_json="$vpngate_users_json" ;;
          *) vpngate_vless_users_json="$vpngate_users_json" ;;
        esac
      else
        yellow "智能出口池 sing-box 配置片段生成失败，本次暂跳过出口池注入。"
        vpngate_outbounds_json="[]"
        vpngate_rules_json="[]"
      fi
    fi
  fi
  if [[ "${SS2022_ENABLED:-0}" == "1" ]]; then
    ensure_ss2022_origin_user
  fi
  if [[ -n "${HY2_MASQUERADE_URL:-}" && "${HY2_MASQUERADE_URL}" =~ ^https?:// ]]; then
    hy2_masq="$HY2_MASQUERADE_URL"
  elif [[ -n "${DOMAIN:-}" && -f "$NGINX_CFG" ]]; then
    hy2_masq="https://127.0.0.1:${TARGET_PORT:-$DEFAULT_TARGET_PORT}"
  fi

  jq_program="$(sing_box_config_jq_program)"
  if ! jq -n \
    --arg domain "${DOMAIN:-}" \
    --arg uuid "${UUID:-}" \
    --arg private_key "${PRIVATE_KEY:-}" \
    --arg public_key "${PUBLIC_KEY:-}" \
    --arg short_id "${SHORT_ID:-}" \
    --arg vless_sni "${VLESS_SNI:-${DOMAIN:-}}" \
    --arg vless_flow "${VLESS_FLOW:-}" \
    --arg vless_handshake_server "${VLESS_HANDSHAKE_SERVER:-127.0.0.1}" \
    --arg vless_handshake_port "${VLESS_HANDSHAKE_PORT:-${TARGET_PORT:-$DEFAULT_TARGET_PORT}}" \
    --arg target_port "${TARGET_PORT:-$DEFAULT_TARGET_PORT}" \
    --arg cert_path "${SSL_DIR}/fullchain.cer" \
    --arg key_path "${SSL_DIR}/private.key" \
    --arg hy2_enabled "${HY2_ENABLED:-0}" \
    --arg hy2_port "${HY2_PORT:-}" \
    --arg hy2_password "${HY2_PASSWORD:-}" \
    --arg hy2_tls_sni "${HY2_TLS_SNI:-${DOMAIN:-}}" \
    --arg hy2_obfs_enabled "${HY2_OBFS_ENABLED:-0}" \
    --arg hy2_obfs_password "${HY2_OBFS_PASSWORD:-}" \
    --arg hy2_masquerade "$hy2_masq" \
    --arg anytls_enabled "${ANYTLS_ENABLED:-0}" \
    --arg anytls_port "${ANYTLS_PORT:-}" \
    --arg anytls_password "${ANYTLS_PASSWORD:-}" \
    --arg anytls_tls_sni "${ANYTLS_TLS_SNI:-${DOMAIN:-}}" \
    --arg ss2022_enabled "${SS2022_ENABLED:-0}" \
    --arg ss2022_port "${SS2022_PORT:-}" \
    --arg ss2022_cipher "${SS2022_CIPHER:-}" \
    --arg ss2022_password "${SS2022_PASSWORD:-}" \
    --arg ss2022_origin_user "${SS2022_ORIGIN_USER:-origin}" \
    --arg ss2022_origin_password "${SS2022_ORIGIN_PASSWORD:-}" \
    --arg argo_enabled "${ARGO_ENABLED:-0}" \
    --arg argo_local_port "${ARGO_LOCAL_PORT:-}" \
    --arg argo_uuid "${ARGO_UUID:-}" \
    --arg argo_ws_path "${ARGO_WS_PATH:-}" \
    --arg public_listen "$public_listen" \
    --argjson vpngate_vless_users "$vpngate_vless_users_json" \
    --argjson vpngate_hy2_users "$vpngate_hy2_users_json" \
    --argjson vpngate_anytls_users "$vpngate_anytls_users_json" \
    --argjson vpngate_ss2022_users "$vpngate_ss2022_users_json" \
    --argjson vpngate_argo_users "$vpngate_argo_users_json" \
    --argjson vpngate_outbounds "$vpngate_outbounds_json" \
    --argjson vpngate_rules "$vpngate_rules_json" \
    --argjson chain_profiles "$chain_profiles_json" \
    "$jq_program" > "$tmp_cfg"; then
    rm -f -- "$tmp_cfg"
    red "生成 sing-box 配置 JSON 失败。"
    return 1
  fi

  if ! "$SING_BOX_BIN" check -c "$tmp_cfg"; then
    rm -f -- "$tmp_cfg"
    red "sing-box check 配置校验失败，拒绝覆盖线上配置。"
    return 1
  fi
  chmod 0600 "$tmp_cfg"
  mv -Tf -- "$tmp_cfg" "$SING_BOX_CFG" || { rm -f -- "$tmp_cfg"; return 1; }

  write_sing_box_service || return 1
  write_sing_box_service_tuning
  svc_daemon_reload || return 1
  svc_enable "$SING_BOX_SERVICE" >/dev/null 2>&1 || true
  svc_restart "$SING_BOX_SERVICE" || return 1
  sleep 1
  if ! svc_is_active "$SING_BOX_SERVICE"; then
    red "sing-box 启动后未保持 active，拒绝把安装标记为成功。"
    svc_logs -u "$SING_BOX_SERVICE" --no-pager -n 30 >&2 || true
    return 1
  fi
}

write_xray_config() {
  write_sing_box_config
}

urlenc() {
  jq -rn --arg v "$1" '$v|@uri'
}

yaml_quote() {
  jq -rn --arg v "$1" '$v|@json'
}

generate_subscription_path() {
  SUB_PATH="sub-$(openssl rand -hex 16)"
}

subscription_url() {
  if [[ -n "${DOMAIN:-}" && -n "${SUB_PORT:-}" && -n "${SUB_PATH:-}" ]]; then
    printf 'https://%s:%s/%s' "$(format_uri_host "$DOMAIN")" "$SUB_PORT" "$SUB_PATH"
  fi
}

print_subscription_links() {
  local sub_url="${1:-}"

  if [[ -z "$sub_url" ]]; then
    sub_url="$(subscription_url)"
  fi
  [[ -n "$sub_url" ]] || return 1

  echo "[智能订阅链接]"
  echo "Auto / 主链接: $sub_url"
  echo "Clash (兼容/Stash): ${sub_url}?target=clash-compatible"
  echo "mihomo (全协议含 AnyTLS): ${sub_url}?target=mihomo"
  echo "Shadowrocket: ${sub_url}?target=shadowrocket-full"
  echo "v2rayN / Base64: ${sub_url}?target=v2rayn"
  echo "Raw URI: ${sub_url}?target=raw"
}

anytls_uri() {
  local e_pass e_sni e_label uri_host
  e_pass="$(urlenc "$ANYTLS_PASSWORD")"
  e_sni="$(urlenc "$ANYTLS_TLS_SNI")"
  e_label="$(urlenc "$NODE_NAME_ANYTLS")"
  uri_host="$(format_uri_host "$ANYTLS_SERVER_ADDR")"
  printf 'anytls://%s@%s:%s/?sni=%s&insecure=0#%s' \
    "$e_pass" "$uri_host" "$ANYTLS_PORT" "$e_sni" "$e_label"
}

ss2022_uri() {
  local e_label userinfo uri_host
  ensure_ss2022_origin_user
  e_label="$(urlenc "$NODE_NAME_SS2022")"
  uri_host="$(format_uri_host "$SS2022_SERVER_ADDR")"
  userinfo="$(printf '%s' "${SS2022_CIPHER}:$(ss2022_client_password)" | base64 -w 0 | tr '+/' '-_' | tr -d '=')"
  printf 'ss://%s@%s:%s#%s' "$userinfo" "$uri_host" "$SS2022_PORT" "$e_label"
}

argo_uri() {
  local e_host e_label e_path e_sni sni uri_host
  normalize_argo_edge_server
  sni="$(argo_client_sni)" || return 1
  e_sni="$(urlenc "$sni")"
  e_host="$(urlenc "$sni")"
  e_path="$(urlenc "$ARGO_WS_PATH")"
  e_label="$(urlenc "$NODE_NAME_ARGO")"
  uri_host="$(format_uri_host "$ARGO_EDGE_SERVER")"
  printf 'vless://%s@%s:443?encryption=none&security=tls&sni=%s&fp=%s&insecure=0&allowInsecure=0&type=ws&host=%s&path=%s#%s' \
    "$ARGO_UUID" "$uri_host" "$e_sni" "$ARGO_CLIENT_FINGERPRINT" "$e_host" "$e_path" "$e_label"
}

emit_vpngate_nodes_common() {
  local subcmd="$1" protocol argo_sni vless_server vless_sni

  [[ -x "$VPNGATE_SCRIPT" ]] || return 0
  protocol="$(vpngate_front_protocol)"
  vpngate_front_protocol_installed "$protocol" || return 0
  case "$protocol" in
    hy2)
      has_hy2_install || return 0
      EGRESS_POOL_HY2_OBFS_PASSWORD="${HY2_OBFS_PASSWORD:-}" \
      "$VPNGATE_SCRIPT" "$subcmd" \
        --server "${HY2_SERVER_ADDR:-$DOMAIN}" \
        --port "$HY2_PORT" \
        --sni "${HY2_TLS_SNI:-$DOMAIN}" \
        --hy2-obfs-enabled "${HY2_OBFS_ENABLED:-0}"
      ;;
    anytls)
      has_anytls_install || return 0
      "$VPNGATE_SCRIPT" "$subcmd" \
        --server "${ANYTLS_SERVER_ADDR:-$DOMAIN}" \
        --port "$ANYTLS_PORT" \
        --sni "${ANYTLS_TLS_SNI:-$DOMAIN}"
      ;;
    ss2022)
      has_ss2022_install || return 0
      EGRESS_POOL_SS2022_SERVER_PASSWORD="${SS2022_PASSWORD:-}" \
      "$VPNGATE_SCRIPT" "$subcmd" \
        --server "${SS2022_SERVER_ADDR:-$DOMAIN}" \
        --port "$SS2022_PORT" \
        --ss2022-cipher "$SS2022_CIPHER"
      ;;
    argo)
      has_argo_install || return 0
      [[ -n "${ARGO_DOMAIN:-}" ]] || resolve_argo_domain "0" || true
      [[ -n "${ARGO_DOMAIN:-}" ]] || return 0
      normalize_argo_edge_server
      argo_sni="$(argo_client_sni)" || return 0
      "$VPNGATE_SCRIPT" "$subcmd" \
        --server "$ARGO_EDGE_SERVER" \
        --port 443 \
        --sni "$argo_sni" \
        --host "$argo_sni" \
        --path "$ARGO_WS_PATH"
      ;;
    *)
      has_vless_install || return 0
      vless_sni="${VLESS_SNI:-$DOMAIN}"
      vless_server="${VLESS_SERVER_ADDR:-$(preferred_direct_server_addr || printf '%s' "$DOMAIN")}"
      [[ -n "$vless_server" && -n "$vless_sni" ]] || return 0
      "$VPNGATE_SCRIPT" "$subcmd" \
        --server "$vless_server" \
        --sni "$vless_sni" \
        --public-key "$PUBLIC_KEY" \
        --short-id "$SHORT_ID"
      ;;
  esac
}

emit_vpngate_uri_nodes() {
  emit_vpngate_nodes_common emit-uri
}

emit_vpngate_clash_nodes() {
  emit_vpngate_nodes_common emit-clash
}

calc_cert_pin_sha256() {
  openssl x509 -in "$SSL_DIR/fullchain.cer" -noout -fingerprint -sha256 2>/dev/null | sed 's/^.*=//'
}

calc_cert_public_key_pin_sha256() {
  openssl x509 -in "$SSL_DIR/fullchain.cer" -pubkey -noout 2>/dev/null \
    | openssl pkey -pubin -outform der 2>/dev/null \
    | openssl dgst -sha256 -binary 2>/dev/null \
    | openssl base64 -A 2>/dev/null
}

resolve_hy2_server_addr() {
  HY2_SERVER_ADDR="$(preferred_direct_server_addr || printf '%s\n' "$DOMAIN")"
  HY2_TLS_SNI="$DOMAIN"
}

print_terminal_qr() {
  local source_file="$1" payload=""

  command -v qrencode >/dev/null 2>&1 || return 0
  payload="$(sed -n '1p' "$source_file" 2>/dev/null | tr -d '\r\n' || true)"
  [[ -n "$payload" ]] || return 0
  printf '%s' "$payload" | qrencode -t ANSIUTF8 || true
}

build_client_files() {
  local e_sni e_pbk e_sid e_label server_addr uri_host uri flow_query sni node_label
  sni="${VLESS_SNI:-$DOMAIN}"
  if [[ -n "${VLESS_SERVER_ADDR:-}" ]]; then
    server_addr="$VLESS_SERVER_ADDR"
  elif [[ -n "${DOMAIN:-}" ]]; then
    server_addr="$(preferred_direct_server_addr || printf '%s\n' "$DOMAIN")"
  else
    server_addr="$(detect_public_ipv4 || true)"
  fi
  [[ -n "$server_addr" ]] || { red "无法检测 VPS 公网 IPv4，无法生成 VLESS 客户端配置"; return 1; }
  [[ -n "$sni" ]] || { red "VLESS REALITY SNI 为空，无法生成客户端配置"; return 1; }
  e_sni="$(urlenc "$sni")"
  e_pbk="$(urlenc "$PUBLIC_KEY")"
  e_sid="$(urlenc "$SHORT_ID")"
  uri_host="$(format_uri_host "$server_addr")"
  node_label="$NODE_NAME_VLESS"
  [[ -n "${VLESS_FLOW:-}" ]] && node_label="vless-reality-vision"
  e_label="$(urlenc "$node_label")"
  flow_query=""
  if [[ -n "${VLESS_FLOW:-}" ]]; then
    flow_query="&flow=$(urlenc "$VLESS_FLOW")"
  fi

  jq -n \
    --arg server "$server_addr" \
    --arg uuid "$UUID" \
    --arg flow "${VLESS_FLOW:-}" \
    --arg sni "$sni" \
    --arg pbk "$PUBLIC_KEY" \
    --arg sid "$SHORT_ID" \
    '{
      "outbounds": [
        ({
          "type": "vless",
          "tag": "proxy",
          "server": $server,
          "server_port": 443,
          "uuid": $uuid,
          "tls": {
            "enabled": true,
            "server_name": $sni,
            "utls": { "enabled": true, "fingerprint": "chrome" },
            "reality": {
              "enabled": true,
              "public_key": $pbk,
              "short_id": $sid
            }
          }
        } + (if $flow != "" then {"flow": $flow} else {} end))
      ]
    }' > "$CLIENT_JSON"
  chmod 0600 "$CLIENT_JSON"

  uri="vless://${UUID}@${uri_host}:443?encryption=none${flow_query}&security=reality&sni=${e_sni}&fp=chrome&pbk=${e_pbk}&sid=${e_sid}&spx=%2F&type=tcp#${e_label}"

  cat > "$SHARE_TXT" <<EOF
sni: $sni
serverAddress: $server_addr
uuid: $UUID
publicKey: $PUBLIC_KEY
shortId: $SHORT_ID
transport: tcp
flow: ${VLESS_FLOW:-none}
mode: $INSTALL_MODE
targetPort: ${VLESS_HANDSHAKE_PORT:-$TARGET_PORT}

=== VLESS URI ===
$uri

=== Client JSON (sing-box) ===
$CLIENT_JSON
EOF
  chmod 0600 "$SHARE_TXT"

  printf '%s\n' "$uri" > "$SUB_RAW_TXT"
  printf '%s\n' "$uri" | base64 -w 0 > "$SUB_B64_TXT"
  chmod 0600 "$SUB_RAW_TXT" "$SUB_B64_TXT"

  if command -v qrencode >/dev/null 2>&1; then
    printf '%s' "$uri" | qrencode -o "$NODE_QR_PNG" -t PNG -s 8 -m 2 >/dev/null 2>&1 || true
    [[ -f "$NODE_QR_PNG" ]] && chmod 0600 "$NODE_QR_PNG" || true
  fi
}

build_chain_client_files() {
  local server_addr="" profile="" uri=""

  has_chain_vless_install || {
    rm -f "$CHAIN_SUB_RAW_TXT" "$CHAIN_SUB_B64_TXT"
    return 0
  }
  server_addr="$(chain_resolve_server_addr || true)"
  [[ -n "$server_addr" ]] || { red "无法检测中转机公网 IPv4，无法生成链式代理节点"; return 1; }

  : > "$CHAIN_SUB_RAW_TXT"
  while IFS= read -r profile; do
    uri="$(chain_profile_vless_uri "$profile" "$server_addr")"
    printf '%s\n' "$uri" >> "$CHAIN_SUB_RAW_TXT"
  done < <(chain_profiles_json | jq -c 'sort_by(.listen_port)[]')
  base64 -w 0 < "$CHAIN_SUB_RAW_TXT" > "$CHAIN_SUB_B64_TXT"
  chmod 0600 "$CHAIN_SUB_RAW_TXT" "$CHAIN_SUB_B64_TXT"
}

show_node_info() {
  if ! load_state; then
    red "未检测到安装记录"
    return
  fi

  if has_vless_install; then
    build_client_files
  fi
  if has_chain_vless_install; then
    build_chain_client_files
  fi

  if has_hy2_install; then
    build_hysteria2_share_files
  fi

  if has_anytls_install; then
    build_anytls_share_files
  fi

  if has_ss2022_install; then
    build_ss2022_share_files
  fi

  if has_argo_install; then
    ensure_argo_quick_service
    build_argo_share_files "0" || true
    save_state
  fi

  build_combined_subscription_files || true

  cyan "================ 节点信息 ================"
  echo "脚本版本: ${APP_VERSION}"
  echo

  if has_vless_install; then
    echo "[VLESS URL]"
    sed -n '/^=== VLESS URI ===$/ {n;p;}' "$SHARE_TXT"
    if command -v qrencode >/dev/null 2>&1 && [[ -f "$SUB_RAW_TXT" ]]; then
      echo
      echo "----- 节点二维码 -----"
      print_terminal_qr "$SUB_RAW_TXT"
    fi
    echo
  fi

  if has_chain_vless_install; then
    echo "[VLESS + Reality + Vision SK5链式代理 URL]"
    sed '/^[[:space:]]*$/d' "$CHAIN_SUB_RAW_TXT"
    echo "链式代理节点数: $(chain_profile_count)"
    echo
  fi

  if has_hy2_install; then
    echo "[Hysteria2 URL]"
    sed -n '/^=== Hysteria2 URI ===$/ {n;p;}' "$HY2_SHARE_TXT"
    [[ -f "$HY2_QR_PNG" ]] && echo "节点二维码 PNG: $HY2_QR_PNG"
    echo
  fi

  if has_anytls_install; then
    echo "[AnyTLS URL / mihomo YAML]"
    if [[ -f "$ANYTLS_SUB_RAW_TXT" ]]; then
      sed -n '1p' "$ANYTLS_SUB_RAW_TXT"
    fi
    [[ -f "$ANYTLS_QR_PNG" ]] && echo "节点二维码 PNG: $ANYTLS_QR_PNG"
    echo
  fi

  if has_ss2022_install; then
    echo "[Shadowsocks-2022 URL]"
    if [[ -f "$SS2022_SUB_RAW_TXT" ]]; then
      sed -n '1p' "$SS2022_SUB_RAW_TXT"
    fi
    [[ -f "$SS2022_QR_PNG" ]] && echo "节点二维码 PNG: $SS2022_QR_PNG"
    echo
  fi

  if has_argo_install; then
    echo "[Argo / Cloudflare Tunnel URL]"
    if [[ -f "$ARGO_SUB_RAW_TXT" ]]; then
      sed '/^[[:space:]]*$/d' "$ARGO_SUB_RAW_TXT"
      [[ -f "$ARGO_QR_PNG" ]] && echo "节点二维码 PNG: $ARGO_QR_PNG"
    else
      yellow "暂未获取到 trycloudflare.com 域名，请查看 cloudflared 日志。"
    fi
    echo
  fi

  if has_subscription_service; then
    local sub_url
    sub_url="$(subscription_url)"
    print_subscription_links "$sub_url"
    [[ -f "$COMBO_QR_PNG" ]] && echo "智能订阅二维码 PNG: $COMBO_QR_PNG"
    echo
    if command -v qrencode >/dev/null 2>&1 && [[ -n "$sub_url" ]]; then
      echo "----- 智能订阅二维码 -----"
      printf '%s' "$sub_url" | qrencode -t ANSIUTF8 || true
      echo
    fi
  elif [[ -f "$COMBO_SUB_RAW_TXT" || -f "$COMBO_SUB_B64_TXT" ]]; then
    echo "[本地合并订阅文件]"
    echo "raw: $COMBO_SUB_RAW_TXT"
    echo "base64: $COMBO_SUB_B64_TXT"
    echo
  fi

  if ! has_vless_install && ! has_chain_vless_install && ! has_hy2_install && ! has_anytls_install && ! has_ss2022_install && ! has_argo_install; then
    yellow "未检测到可展示的协议配置"
  fi

  cyan "========================================"
}

install_hysteria2_binary() {
  install_sing_box
}

prompt_hy2_obfs() {
  HY2_OBFS_ENABLED="0"
  HY2_OBFS_PASSWORD=""
}

generate_alnum_secret() {
  local length="${1:-20}"
  python3 - "$length" <<'PY'
import secrets
import string
import sys

length = int(sys.argv[1])
alphabet = string.ascii_letters + string.digits
print(''.join(secrets.choice(alphabet) for _ in range(length)), end='')
PY
}

generate_hy2_password() {
  HY2_PASSWORD="$(generate_alnum_secret 20)"
  if [[ "${HY2_OBFS_ENABLED:-0}" == "1" ]]; then
    HY2_OBFS_PASSWORD="$(generate_alnum_secret 20)"
  else
    HY2_OBFS_PASSWORD=""
  fi
}

generate_anytls_password() {
  ANYTLS_PASSWORD="$(generate_alnum_secret 24)"
}

cpu_has_aes_accel() {
  if [[ -r /proc/cpuinfo ]] && grep -qiE '(^flags|^Features)[[:space:]]*:.*(^|[[:space:]])aes($|[[:space:]])' /proc/cpuinfo; then
    return 0
  fi
  return 1
}

ss2022_cipher_supports_multi_user() {
  case "${1:-${SS2022_CIPHER:-}}" in
    2022-blake3-aes-128-gcm|2022-blake3-aes-256-gcm)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

select_ss2022_cipher() {
  if cpu_has_aes_accel; then
    SS2022_CIPHER="2022-blake3-aes-128-gcm"
  else
    SS2022_CIPHER="2022-blake3-chacha20-poly1305"
  fi
}

ss2022_key_bytes() {
  case "${SS2022_CIPHER:-}" in
    2022-blake3-aes-128-gcm)
      printf '16'
      ;;
    *)
      printf '32'
      ;;
  esac
}

generate_ss2022_password() {
  local preserve_cipher="${1:-0}"
  if [[ "$preserve_cipher" != "1" || -z "${SS2022_CIPHER:-}" ]]; then
    select_ss2022_cipher
  fi
  SS2022_PASSWORD="$(openssl rand -base64 "$(ss2022_key_bytes)")"
  if ss2022_cipher_supports_multi_user "$SS2022_CIPHER"; then
    generate_ss2022_origin_password
  else
    SS2022_ORIGIN_PASSWORD=""
  fi
}

generate_ss2022_origin_password() {
  SS2022_ORIGIN_PASSWORD="$(openssl rand -base64 "$(ss2022_key_bytes)")"
}

ensure_ss2022_origin_user() {
  SS2022_ORIGIN_USER="${SS2022_ORIGIN_USER:-origin}"
  if ! ss2022_cipher_supports_multi_user "$SS2022_CIPHER"; then
    SS2022_ORIGIN_PASSWORD=""
    return 0
  fi
  if [[ -z "${SS2022_ORIGIN_PASSWORD:-}" ]]; then
    generate_ss2022_origin_password
  fi
}

ss2022_client_password() {
  if ss2022_cipher_supports_multi_user "$SS2022_CIPHER"; then
    ensure_ss2022_origin_user
    printf '%s:%s' "$SS2022_PASSWORD" "$SS2022_ORIGIN_PASSWORD"
  else
    printf '%s' "$SS2022_PASSWORD"
  fi
}

resolve_anytls_server_addr() {
  ANYTLS_SERVER_ADDR="$(preferred_direct_server_addr || printf '%s\n' "$DOMAIN")"
  ANYTLS_TLS_SNI="$DOMAIN"
}

resolve_ss2022_server_addr() {
  SS2022_SERVER_ADDR="$(preferred_direct_server_addr || printf '%s\n' "$DOMAIN")"
}

write_anytls_config() {
  write_sing_box_config
}

build_anytls_share_files() {
  local label uri
  resolve_anytls_server_addr
  label="$NODE_NAME_ANYTLS"
  uri="$(anytls_uri)"

  cat > "$ANYTLS_CLIENT_YAML" <<EOF
mixed-port: 7890
allow-lan: false
mode: rule
log-level: info
ipv6: false

dns:
  enable: true
  ipv6: false
  enhanced-mode: fake-ip
  default-nameserver:
    - 223.5.5.5
    - 119.29.29.29
    - 1.1.1.1
  nameserver:
    - https://1.1.1.1/dns-query
    - https://8.8.8.8/dns-query
  proxy-server-nameserver:
    - https://1.1.1.1/dns-query
    - https://8.8.8.8/dns-query

proxies:
  - name: $(yaml_quote "$label")
    type: anytls
    server: $(yaml_quote "$ANYTLS_SERVER_ADDR")
    port: ${ANYTLS_PORT}
    password: $(yaml_quote "$ANYTLS_PASSWORD")
    client-fingerprint: chrome
    udp: true
    sni: $(yaml_quote "$ANYTLS_TLS_SNI")
    alpn:
      - h2
      - http/1.1
    skip-cert-verify: false

proxy-groups:
  - name: PROXY
    type: select
    proxies:
      - $(yaml_quote "$label")
      - DIRECT

rules:
  - GEOIP,CN,DIRECT
  - MATCH,PROXY
EOF

  cat > "$ANYTLS_SHARE_TXT" <<EOF
domain: $DOMAIN
serverAddress: ${ANYTLS_SERVER_ADDR}
serverPort: ${ANYTLS_PORT}
sni: ${ANYTLS_TLS_SNI}
password: ${ANYTLS_PASSWORD}
client: mihomo / Clash Meta compatible
uri: ${uri}
note: 需要放行 TCP ${ANYTLS_PORT}，域名应直连服务器 IP（Cloudflare DNS-only/灰云），不能走橙云代理。

=== AnyTLS mihomo Client YAML ===
$ANYTLS_CLIENT_YAML
EOF

  printf '%s\n' "$uri" > "$ANYTLS_SUB_RAW_TXT"
  base64 -w 0 < "$ANYTLS_SUB_RAW_TXT" > "$ANYTLS_SUB_B64_TXT"
  chmod 0600 "$ANYTLS_CLIENT_YAML" "$ANYTLS_SHARE_TXT" "$ANYTLS_SUB_RAW_TXT" "$ANYTLS_SUB_B64_TXT"

  if command -v qrencode >/dev/null 2>&1; then
    printf '%s' "$uri" | qrencode -o "$ANYTLS_QR_PNG" -t PNG -s 8 -m 2 >/dev/null 2>&1 || true
    [[ -f "$ANYTLS_QR_PNG" ]] && chmod 0600 "$ANYTLS_QR_PNG" || true
  fi
}

install_anytls_core() {
  if ! cert_matches_domain || ! cert_is_currently_valid; then
    red "当前域名证书不可用，请先执行菜单 4 修复证书。"
    return 1
  fi

  install_sing_box
  resolve_anytls_server_addr
  pick_anytls_port
  generate_anytls_password
  ANYTLS_ENABLED="1"
  write_anytls_config
  build_anytls_share_files
  return 0
}

show_anytls_node_info() {
  if ! load_state || [[ "${ANYTLS_ENABLED:-0}" != "1" ]]; then
    red "未检测到 AnyTLS 安装记录"
    return
  fi

  if [[ ! -f "$ANYTLS_SHARE_TXT" || ! -f "$ANYTLS_CLIENT_YAML" || ! -f "$ANYTLS_SUB_B64_TXT" ]]; then
    build_anytls_share_files
  fi

  cyan "============== AnyTLS 节点信息 =============="
  echo "[AnyTLS URL / mihomo YAML]"
  if [[ -f "$ANYTLS_SUB_RAW_TXT" ]]; then
    sed -n '1p' "$ANYTLS_SUB_RAW_TXT"
  fi
  cyan "============================================="
}

write_ss2022_config() {
  write_sing_box_config
}

build_ss2022_share_files() {
  local label old_origin_user old_origin_password client_pw uri
  resolve_ss2022_server_addr
  old_origin_user="${SS2022_ORIGIN_USER:-}"
  old_origin_password="${SS2022_ORIGIN_PASSWORD:-}"
  ensure_ss2022_origin_user
  if [[ "$old_origin_user" != "$SS2022_ORIGIN_USER" || "$old_origin_password" != "$SS2022_ORIGIN_PASSWORD" ]]; then
    save_state
  fi
  label="$NODE_NAME_SS2022"
  client_pw="$(ss2022_client_password)"
  uri="$(ss2022_uri)"

  cat > "$SS2022_CLIENT_YAML" <<EOF
mixed-port: 7890
allow-lan: false
mode: rule
log-level: info
ipv6: true

dns:
  enable: true
  ipv6: true
  enhanced-mode: fake-ip
  nameserver:
    - https://1.1.1.1/dns-query
    - https://8.8.8.8/dns-query

proxies:
  - name: $(yaml_quote "$label")
    type: ss
    server: $(yaml_quote "$SS2022_SERVER_ADDR")
    port: ${SS2022_PORT}
    cipher: $(yaml_quote "$SS2022_CIPHER")
    password: $(yaml_quote "$client_pw")
    udp: true
    tfo: true
    ip-version: ipv4-prefer

proxy-groups:
  - name: PROXY
    type: select
    proxies:
      - $(yaml_quote "$label")
      - DIRECT

rules:
  - GEOIP,CN,DIRECT
  - MATCH,PROXY
EOF

  cat > "$SS2022_SHARE_TXT" <<EOF
domain: $DOMAIN
serverAddress: ${SS2022_SERVER_ADDR}
serverPort: ${SS2022_PORT}
cipher: ${SS2022_CIPHER}
password: ${client_pw}
client: mihomo / Clash Meta compatible
uri: ${uri}
note: 需要放行 TCP/UDP ${SS2022_PORT}，域名应直连服务器 IP（Cloudflare DNS-only/灰云），不能走橙云代理。

=== Shadowsocks-2022 URI ===
${uri}

=== Shadowsocks-2022 mihomo Client YAML ===
$SS2022_CLIENT_YAML
EOF

  printf '%s\n' "$uri" > "$SS2022_SUB_RAW_TXT"
  base64 -w 0 < "$SS2022_SUB_RAW_TXT" > "$SS2022_SUB_B64_TXT"
  chmod 0600 "$SS2022_CLIENT_YAML" "$SS2022_SHARE_TXT" "$SS2022_SUB_RAW_TXT" "$SS2022_SUB_B64_TXT"

  if command -v qrencode >/dev/null 2>&1; then
    printf '%s' "$uri" | qrencode -o "$SS2022_QR_PNG" -t PNG -s 8 -m 2 >/dev/null 2>&1 || true
    [[ -f "$SS2022_QR_PNG" ]] && chmod 0600 "$SS2022_QR_PNG" || true
  fi
}

install_ss2022_core() {
  install_sing_box
  resolve_ss2022_server_addr
  pick_ss2022_port
  generate_ss2022_password
  SS2022_ENABLED="1"
  write_ss2022_config
  build_ss2022_share_files
  return 0
}

show_ss2022_node_info() {
  if ! load_state || [[ "${SS2022_ENABLED:-0}" != "1" ]]; then
    red "未检测到 Shadowsocks-2022 安装记录"
    return
  fi

  if [[ ! -f "$SS2022_SHARE_TXT" || ! -f "$SS2022_CLIENT_YAML" || ! -f "$SS2022_SUB_B64_TXT" ]]; then
    build_ss2022_share_files
  fi

  cyan "============== Shadowsocks-2022 节点信息 =============="
  echo "[Shadowsocks-2022 URL]"
  if [[ -f "$SS2022_SUB_RAW_TXT" ]]; then
    sed -n '1p' "$SS2022_SUB_RAW_TXT"
  fi
  cyan "======================================================="
}

write_hysteria2_config() {
  write_sing_box_config
}

build_hysteria2_share_files() {
  local e_auth e_label e_obfs_pass e_sni nohop_uri uri pin_sha256 uri_host sb_port_range=""
  resolve_hy2_server_addr
  pin_sha256="$(calc_cert_pin_sha256 || true)"
  uri_host="$(format_uri_host "$HY2_SERVER_ADDR")"
  e_auth="$(urlenc "$HY2_PASSWORD")"
  e_sni="$(urlenc "$HY2_TLS_SNI")"
  e_label="$(urlenc "$NODE_NAME_HY2")"
  if [[ -n "${HY2_PORT_RANGE:-}" ]]; then
    sb_port_range="${HY2_PORT_RANGE//-/:}"
    uri="hysteria2://${e_auth}@${uri_host}:${HY2_PORT}/?mport=${HY2_PORT_RANGE}&insecure=0&sni=${e_sni}&alpn=h3"
  else
    uri="hysteria2://${e_auth}@${uri_host}:${HY2_PORT}/?insecure=0&sni=${e_sni}&alpn=h3"
  fi
  nohop_uri="hysteria2://${e_auth}@${uri_host}:${HY2_PORT}/?insecure=0&sni=${e_sni}&alpn=h3"
  if [[ "${HY2_OBFS_ENABLED:-0}" == "1" ]]; then
    e_obfs_pass="$(urlenc "$HY2_OBFS_PASSWORD")"
    uri="${uri}&obfs=salamander&obfs-password=${e_obfs_pass}"
    nohop_uri="${nohop_uri}&obfs=salamander&obfs-password=${e_obfs_pass}"
  fi
  uri="${uri}#${e_label}"
  nohop_uri="${nohop_uri}#${e_label}"

  cat > "$HY2_CLIENT_YAML" <<EOF
server: ${uri_host}:${HY2_PORT}${HY2_PORT_RANGE:+,${HY2_PORT_RANGE}}
auth: ${HY2_PASSWORD}
bandwidth:
  up: ${HY2_CLIENT_UP_MBPS} mbps
  down: ${HY2_CLIENT_DOWN_MBPS} mbps
tls:
  sni: ${HY2_TLS_SNI}
  insecure: false
quic:
  initStreamReceiveWindow: 16777216
  maxStreamReceiveWindow: 16777216
  initConnReceiveWindow: 33554432
  maxConnReceiveWindow: 33554432
fastOpen: true
EOF

  if [[ "${HY2_OBFS_ENABLED:-0}" == "1" ]]; then
    cat >> "$HY2_CLIENT_YAML" <<EOF
obfs:
  type: salamander
  salamander:
    password: ${HY2_OBFS_PASSWORD}
EOF
  fi

  cat >> "$HY2_CLIENT_YAML" <<EOF
socks5:
  listen: 127.0.0.1:1080
transport:
  udp:
    hopInterval: 30s
EOF

  cat > "$HY2_CLIENT_OFFICIAL_YAML" <<EOF
server: ${uri_host}:${HY2_PORT}${HY2_PORT_RANGE:+,${HY2_PORT_RANGE}}
auth: ${HY2_PASSWORD}
bandwidth:
  up: ${HY2_CLIENT_UP_MBPS} mbps
  down: ${HY2_CLIENT_DOWN_MBPS} mbps
tls:
  sni: ${HY2_TLS_SNI}
  insecure: false
  # pinSHA256: ${pin_sha256}
quic:
  initStreamReceiveWindow: 16777216
  maxStreamReceiveWindow: 16777216
  initConnReceiveWindow: 33554432
  maxConnReceiveWindow: 33554432
fastOpen: true
socks5:
  listen: 127.0.0.1:1080
transport:
  udp:
    hopInterval: 30s
EOF

  if [[ "${HY2_OBFS_ENABLED:-0}" == "1" ]]; then
    cat >> "$HY2_CLIENT_OFFICIAL_YAML" <<EOF
obfs:
  type: salamander
  salamander:
    password: ${HY2_OBFS_PASSWORD}
EOF
  fi

  jq -n \
    --arg server "$HY2_SERVER_ADDR" \
    --argjson port "$HY2_PORT" \
    --arg port_range "$sb_port_range" \
    --arg password "$HY2_PASSWORD" \
    --argjson up "$HY2_CLIENT_UP_MBPS" \
    --argjson down "$HY2_CLIENT_DOWN_MBPS" \
    --arg sni "$HY2_TLS_SNI" \
    --arg obfs_enabled "${HY2_OBFS_ENABLED:-0}" \
    --arg obfs_password "${HY2_OBFS_PASSWORD:-}" \
    '{
      "outbounds": [
        ({
          "type": "hysteria2",
          "tag": "hy2-out",
          "server": $server,
          "server_port": $port,
          "password": $password,
          "up_mbps": $up,
          "down_mbps": $down,
          "tls": {
            "enabled": true,
            "server_name": $sni,
            "insecure": false,
            "alpn": ["h3"]
          }
        }
        + (if $port_range != "" then {"server_ports": [$port_range], "hop_interval": "30s"} else {} end)
        + (if $obfs_enabled == "1" and $obfs_password != "" then {"obfs": {"type": "salamander", "password": $obfs_password}} else {} end))
      ]
    }' > "$HY2_CLIENT_SINGBOX_JSON"

  cat > "$HY2_SHARE_TXT" <<EOF
domain: $DOMAIN
serverAddress: ${HY2_SERVER_ADDR}
serverPort: ${HY2_PORT}
serverPorts: ${HY2_PORT_RANGE}
sni: ${HY2_TLS_SNI}
auth: $HY2_PASSWORD
obfs: $( [[ "${HY2_OBFS_ENABLED:-0}" == "1" ]] && echo "salamander" || echo "off" )
obfsPassword: $( [[ "${HY2_OBFS_ENABLED:-0}" == "1" ]] && echo "$HY2_OBFS_PASSWORD" || echo "-" )
masqueradeUrl: ${HY2_MASQUERADE_URL}
tlsInsecure: false
clientBandwidth: up ${HY2_CLIENT_UP_MBPS} Mbps / down ${HY2_CLIENT_DOWN_MBPS} Mbps
serverBandwidth: unset
firewallRequired: allow UDP ${HY2_PORT}
firewallPortHoppingOptional: allow UDP ${HY2_PORT_RANGE}
pinSHA256(optional): ${pin_sha256}

=== Hysteria2 URI ===
$nohop_uri

=== Hysteria2 URI (Port Hopping / Advanced) ===
$uri

=== Client YAML ===
$HY2_CLIENT_YAML

=== Official Client YAML ===
$HY2_CLIENT_OFFICIAL_YAML

=== sing-box Client JSON ===
$HY2_CLIENT_SINGBOX_JSON
EOF

  printf '%s\n' "$nohop_uri" > "$HY2_SUB_RAW_TXT"
  printf '%s\n' "$nohop_uri" > "$HY2_SUB_NOHOP_RAW_TXT"
  printf '%s\n' "$nohop_uri" | base64 -w 0 > "$HY2_SUB_B64_TXT"
  chmod 0600 "$HY2_CLIENT_YAML" "$HY2_CLIENT_OFFICIAL_YAML" "$HY2_CLIENT_SINGBOX_JSON" \
    "$HY2_SHARE_TXT" "$HY2_SUB_RAW_TXT" "$HY2_SUB_NOHOP_RAW_TXT" "$HY2_SUB_B64_TXT"

  if command -v qrencode >/dev/null 2>&1; then
    printf '%s' "$nohop_uri" | qrencode -o "$HY2_QR_PNG" -t PNG -s 8 -m 2 >/dev/null 2>&1 || true
    [[ -f "$HY2_QR_PNG" ]] && chmod 0600 "$HY2_QR_PNG" || true
  fi
}

write_uri_subscription_raw() {
  local out_file="$1" tmp_file=""
  mkdir -p "$(dirname "$out_file")"
  tmp_file="$(mktemp "${out_file}.tmp.XXXXXX")"

  if has_vless_install; then
    build_client_files
    if [[ -f "$SUB_RAW_TXT" ]]; then
      sed '/^[[:space:]]*$/d' "$SUB_RAW_TXT" >> "$tmp_file"
    fi
  fi

  if has_chain_vless_install; then
    build_chain_client_files
    if [[ -f "$CHAIN_SUB_RAW_TXT" ]]; then
      sed '/^[[:space:]]*$/d' "$CHAIN_SUB_RAW_TXT" >> "$tmp_file"
    fi
  fi

  if has_hy2_install; then
    build_hysteria2_share_files
    if [[ -f "$HY2_SUB_RAW_TXT" ]]; then
      sed '/^[[:space:]]*$/d' "$HY2_SUB_RAW_TXT" >> "$tmp_file"
    fi
  fi

  if has_anytls_install; then
    build_anytls_share_files
    if [[ -f "$ANYTLS_SUB_RAW_TXT" ]]; then
      sed '/^[[:space:]]*$/d' "$ANYTLS_SUB_RAW_TXT" >> "$tmp_file"
    else
      anytls_uri >> "$tmp_file"
      printf '\n' >> "$tmp_file"
    fi
  fi

  if has_ss2022_install; then
    build_ss2022_share_files
    if [[ -f "$SS2022_SUB_RAW_TXT" ]]; then
      sed '/^[[:space:]]*$/d' "$SS2022_SUB_RAW_TXT" >> "$tmp_file"
    else
      ss2022_uri >> "$tmp_file"
      printf '\n' >> "$tmp_file"
    fi
  fi

  if has_argo_install; then
    if [[ "${SUB_ARGO_PRE_RESOLVED:-0}" != "1" ]]; then
      ensure_argo_quick_service
      resolve_argo_domain "0" || true
    fi
    if [[ -n "${ARGO_DOMAIN:-}" ]]; then
      build_argo_share_files "0" || true
      if [[ -f "$ARGO_SUB_RAW_TXT" ]]; then
        sed '/^[[:space:]]*$/d' "$ARGO_SUB_RAW_TXT" >> "$tmp_file"
      else
        argo_uri >> "$tmp_file" || true
        printf '\n' >> "$tmp_file"
      fi
    fi
  fi

  if has_vpngate_install; then
    emit_vpngate_uri_nodes >> "$tmp_file" || true
  fi

  if [[ ! -s "$tmp_file" ]]; then
    rm -f -- "$tmp_file" "$out_file"
    return 1
  fi
  chmod 0640 "$tmp_file"
  mv -f -- "$tmp_file" "$out_file"
}

append_clash_proxy_names_to_file() {
  local target_file="$1" name
  shift
  for name in "$@"; do
    printf '      - %s\n' "$(yaml_quote "$name")" >> "$target_file"
  done
}

build_subscription_clash_yaml_variant() {
  local target_file="$1" include_anytls="${2:-1}"
  local proxies=()
  local name argo_sni tmp_file="" vless_server vless_sni chain_server profile
  local p_port p_uuid p_flow p_sni p_pbk p_sid p_name vg_yaml vg_proto

  mkdir -p "$SUBSCRIPTION_DIR"
  tmp_file="$(mktemp "${target_file}.tmp.XXXXXX")"

  cat > "$tmp_file" <<EOF
mixed-port: 7890
allow-lan: false
mode: rule
log-level: info
ipv6: false

dns:
  enable: true
  ipv6: false
  enhanced-mode: fake-ip
  default-nameserver:
    - 223.5.5.5
    - 119.29.29.29
    - 1.1.1.1
  nameserver:
    - https://1.1.1.1/dns-query
    - https://8.8.8.8/dns-query
  proxy-server-nameserver:
    - https://1.1.1.1/dns-query
    - https://8.8.8.8/dns-query

proxies:
EOF

  if has_vless_install; then
    vless_sni="${VLESS_SNI:-$DOMAIN}"
    if [[ -n "${VLESS_SERVER_ADDR:-}" ]]; then
      vless_server="$VLESS_SERVER_ADDR"
    elif [[ -n "${DOMAIN:-}" ]]; then
      vless_server="$(preferred_direct_server_addr || printf '%s' "$DOMAIN")"
    else
      vless_server="$(detect_public_ipv4 || true)"
    fi
    if [[ -n "$vless_server" && -n "$vless_sni" ]]; then
      name="$NODE_NAME_VLESS"
      [[ -n "${VLESS_FLOW:-}" ]] && name="vless-reality-vision"
      proxies+=("$name")
      cat >> "$tmp_file" <<EOF
  - name: $(yaml_quote "$name")
    type: vless
    server: $(yaml_quote "$vless_server")
    port: 443
    uuid: $(yaml_quote "$UUID")
    encryption: ""
    network: tcp
    tls: true
    udp: true
    ip-version: ipv4-prefer
    packet-encoding: xudp
    servername: $(yaml_quote "$vless_sni")
    client-fingerprint: chrome
EOF
      if [[ -n "${VLESS_FLOW:-}" ]]; then
        printf '    flow: %s\n' "$(yaml_quote "$VLESS_FLOW")" >> "$tmp_file"
      fi
      cat >> "$tmp_file" <<EOF
    reality-opts:
      public-key: $(yaml_quote "$PUBLIC_KEY")
      short-id: $(yaml_quote "$SHORT_ID")
EOF
    fi
  fi

  if has_chain_vless_install; then
    chain_server="$(chain_resolve_server_addr || true)"
    if [[ -n "$chain_server" ]]; then
      while IFS= read -r profile; do
        [[ -n "$profile" ]] || continue
        p_port="$(jq -r '.listen_port' <<< "$profile")"
        p_uuid="$(jq -r '.uuid' <<< "$profile")"
        p_flow="$(jq -r '.flow // "xtls-rprx-vision"' <<< "$profile")"
        p_sni="$(jq -r '.sni' <<< "$profile")"
        p_pbk="$(jq -r '.public_key' <<< "$profile")"
        p_sid="$(jq -r '.short_id' <<< "$profile")"
        p_name="$(jq -r '.name // ""' <<< "$profile")"
        [[ -n "$p_name" ]] || p_name="vless-chain-${p_port}"
        proxies+=("$p_name")
        cat >> "$tmp_file" <<EOF
  - name: $(yaml_quote "$p_name")
    type: vless
    server: $(yaml_quote "$chain_server")
    port: ${p_port}
    uuid: $(yaml_quote "$p_uuid")
    encryption: ""
    flow: $(yaml_quote "$p_flow")
    network: tcp
    tls: true
    udp: true
    ip-version: ipv4-prefer
    packet-encoding: xudp
    servername: $(yaml_quote "$p_sni")
    client-fingerprint: chrome
    reality-opts:
      public-key: $(yaml_quote "$p_pbk")
      short-id: $(yaml_quote "$p_sid")
EOF
      done < <(chain_profiles_json | jq -c 'sort_by(.listen_port)[]')
    fi
  fi

  if has_hy2_install; then
    name="$NODE_NAME_HY2"
    proxies+=("$name")
    cat >> "$tmp_file" <<EOF
  - name: $(yaml_quote "$name")
    type: hysteria2
    server: $(yaml_quote "$HY2_SERVER_ADDR")
    port: ${HY2_PORT}
EOF
    if [[ "$include_anytls" == "1" && -n "${HY2_PORT_RANGE:-}" ]]; then
      cat >> "$tmp_file" <<EOF
    ports: $(yaml_quote "${HY2_PORT_RANGE}")
    hop-interval: 30
EOF
    fi
    cat >> "$tmp_file" <<EOF
    password: $(yaml_quote "$HY2_PASSWORD")
    up: $(yaml_quote "${HY2_CLIENT_UP_MBPS} Mbps")
    down: $(yaml_quote "${HY2_CLIENT_DOWN_MBPS} Mbps")
    sni: $(yaml_quote "$HY2_TLS_SNI")
    skip-cert-verify: false
    udp: true
    ip-version: ipv4-prefer
    alpn:
      - h3
EOF
    if [[ "${HY2_OBFS_ENABLED:-0}" == "1" ]]; then
      cat >> "$tmp_file" <<EOF
    obfs: salamander
    obfs-password: $(yaml_quote "$HY2_OBFS_PASSWORD")
EOF
    fi
  fi

  if [[ "$include_anytls" == "1" ]] && has_anytls_install; then
    name="$NODE_NAME_ANYTLS"
    proxies+=("$name")
    cat >> "$tmp_file" <<EOF
  - name: $(yaml_quote "$name")
    type: anytls
    server: $(yaml_quote "$ANYTLS_SERVER_ADDR")
    port: ${ANYTLS_PORT}
    password: $(yaml_quote "$ANYTLS_PASSWORD")
    client-fingerprint: chrome
    udp: true
    sni: $(yaml_quote "$ANYTLS_TLS_SNI")
    alpn:
      - h2
      - http/1.1
    skip-cert-verify: false
EOF
  fi

  if has_ss2022_install; then
    name="$NODE_NAME_SS2022"
    proxies+=("$name")
    cat >> "$tmp_file" <<EOF
  - name: $(yaml_quote "$name")
    type: ss
    server: $(yaml_quote "$SS2022_SERVER_ADDR")
    port: ${SS2022_PORT}
    cipher: $(yaml_quote "$SS2022_CIPHER")
    password: $(yaml_quote "$(ss2022_client_password)")
    udp: true
    tfo: true
    ip-version: ipv4-prefer
EOF
  fi

  if has_argo_install; then
    if [[ "${SUB_ARGO_PRE_RESOLVED:-0}" != "1" ]]; then
      ensure_argo_quick_service
      resolve_argo_domain "0" || true
    fi
    if [[ -n "${ARGO_DOMAIN:-}" ]]; then
      normalize_argo_edge_server
      if argo_sni="$(argo_client_sni)"; then
        name="$NODE_NAME_ARGO"
        proxies+=("$name")
        cat >> "$tmp_file" <<EOF
  - name: $(yaml_quote "$name")
    type: vless
    server: $(yaml_quote "$ARGO_EDGE_SERVER")
    port: 443
    uuid: $(yaml_quote "$ARGO_UUID")
    encryption: ""
    network: ws
    tls: true
    udp: true
    ip-version: ipv4-prefer
    servername: $(yaml_quote "$argo_sni")
    client-fingerprint: $(yaml_quote "$ARGO_CLIENT_FINGERPRINT")
    skip-cert-verify: false
    ws-opts:
      path: $(yaml_quote "$ARGO_WS_PATH")
      headers:
        Host: $(yaml_quote "$argo_sni")
EOF
      fi
    fi
  fi

  if has_vpngate_install; then
    vg_proto="$(vpngate_front_protocol)"
    if vpngate_front_protocol_installed "$vg_proto" && [[ "$include_anytls" == "1" || "$vg_proto" != "anytls" ]]; then
      vg_yaml="$(emit_vpngate_clash_nodes || true)"
      if [[ -n "$vg_yaml" ]]; then
        while IFS= read -r name; do
          [[ -n "$name" ]] && proxies+=("$name")
        done < <("$VPNGATE_SCRIPT" names 2>/dev/null || true)
        printf '%s\n' "$vg_yaml" >> "$tmp_file"
      fi
    fi
  fi

  if [[ "${#proxies[@]}" -eq 0 ]]; then
    rm -f -- "$tmp_file" "$target_file"
    return 1
  fi

  cat >> "$tmp_file" <<EOF

proxy-groups:
  - name: PROXY
    type: select
    proxies:
EOF
  append_clash_proxy_names_to_file "$tmp_file" "${proxies[@]}"
  cat >> "$tmp_file" <<EOF
      - DIRECT

rules:
  - GEOIP,CN,DIRECT
  - MATCH,PROXY
EOF

  chmod 0640 "$tmp_file"
  mv -f -- "$tmp_file" "$target_file"
}

build_subscription_clash_yaml() {
  build_subscription_clash_yaml_variant "$SUB_CLASH_YAML" "1"
}

build_subscription_clash_compatible_yaml() {
  build_subscription_clash_yaml_variant "$SUB_CLASH_COMPAT_YAML" "0"
}

build_subscription_clash_stable_yaml() {
  local proxies=()
  local name argo_sni tmp_file=""

  mkdir -p "$SUBSCRIPTION_DIR"
  tmp_file="$(mktemp "${SUB_CLASH_STABLE_YAML}.tmp.XXXXXX")"

  cat > "$tmp_file" <<EOF
mixed-port: 7890
allow-lan: false
mode: rule
log-level: info
ipv6: false

dns:
  enable: true
  ipv6: false
  enhanced-mode: fake-ip
  default-nameserver:
    - 223.5.5.5
    - 119.29.29.29
    - 1.1.1.1
  nameserver:
    - https://1.1.1.1/dns-query
    - https://8.8.8.8/dns-query
  proxy-server-nameserver:
    - https://1.1.1.1/dns-query
    - https://8.8.8.8/dns-query

proxies:
EOF

  if has_argo_install; then
    if [[ "${SUB_ARGO_PRE_RESOLVED:-0}" != "1" ]]; then
      ensure_argo_quick_service
      resolve_argo_domain "0" || true
    fi
    if [[ -n "${ARGO_DOMAIN:-}" ]]; then
      normalize_argo_edge_server
      if argo_sni="$(argo_client_sni)"; then
        name="$NODE_NAME_ARGO"
        proxies+=("$name")
        cat >> "$tmp_file" <<EOF
  - name: $(yaml_quote "$name")
    type: vless
    server: $(yaml_quote "$ARGO_EDGE_SERVER")
    port: 443
    uuid: $(yaml_quote "$ARGO_UUID")
    encryption: ""
    network: ws
    tls: true
    udp: true
    ip-version: ipv4-prefer
    servername: $(yaml_quote "$argo_sni")
    client-fingerprint: $(yaml_quote "$ARGO_CLIENT_FINGERPRINT")
    skip-cert-verify: false
    ws-opts:
      path: $(yaml_quote "$ARGO_WS_PATH")
      headers:
        Host: $(yaml_quote "$argo_sni")
EOF
      fi
    fi
  fi

  if [[ "${#proxies[@]}" -eq 0 ]]; then
    rm -f -- "$tmp_file" "$SUB_CLASH_STABLE_YAML"
    return 1
  fi

  cat >> "$tmp_file" <<EOF

proxy-groups:
  - name: PROXY
    type: select
    proxies:
EOF
  append_clash_proxy_names_to_file "$tmp_file" "${proxies[@]}"
  cat >> "$tmp_file" <<EOF
      - DIRECT

rules:
  - GEOIP,CN,DIRECT
  - MATCH,PROXY
EOF

  chmod 0640 "$tmp_file"
  mv -f -- "$tmp_file" "$SUB_CLASH_STABLE_YAML"
}

build_subscription_index_html() {
  local url tmp_file=""
  url="$(subscription_url)"
  tmp_file="$(mktemp "${SUB_INDEX_HTML}.tmp.XXXXXX")"

  cat > "$tmp_file" <<EOF
<!doctype html>
<html lang="zh-CN">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width,initial-scale=1">
  <title>${APP_NAME} subscription</title>
  <style>
    body{font-family:system-ui,-apple-system,Segoe UI,Roboto,Arial,sans-serif;margin:0;background:#f7f7f8;color:#18181b}
    main{max-width:760px;margin:8vh auto;padding:0 20px}
    h1{font-size:28px;margin:0 0 10px}
    p{line-height:1.7;color:#52525b}
    a{display:block;margin:10px 0;padding:12px 14px;background:#fff;border:1px solid #e4e4e7;border-radius:8px;color:#18181b;text-decoration:none}
    code{word-break:break-all;background:#fff;border:1px solid #e4e4e7;border-radius:6px;padding:2px 6px}
  </style>
</head>
<body>
  <main>
    <h1>${APP_NAME}</h1>
    <p>主订阅链接会按客户端 User-Agent 自动返回 Clash 兼容档 / mihomo 全量 YAML、通用 Base64 URI 或本说明页。</p>
    <p><code>${url}</code></p>
    <a href="${url}?target=clash-compatible">Clash / Stash 兼容 YAML（不含 AnyTLS）</a>
    <a href="${url}?target=mihomo">mihomo / Clash Meta 全量 YAML（含 AnyTLS / HY2 端口跳跃）</a>
$( if [[ -s "$SUB_CLASH_STABLE_YAML" ]]; then printf '    <a href="%s?target=clash-stable">Argo 稳定备用 YAML</a>\n' "$url"; fi )
    <a href="${url}?target=shadowrocket-full">Shadowrocket Base64</a>
    <a href="${url}?target=v2rayn">v2rayN / Base64 URI</a>
    <a href="${url}?target=raw">Raw URI</a>
  </main>
</body>
</html>
EOF
  chmod 0640 "$tmp_file"
  mv -f -- "$tmp_file" "$SUB_INDEX_HTML"
}

write_subscription_server_script() {
  local tmp_file=""
  tmp_file="$(mktemp "${SUB_SERVER_SCRIPT}.tmp.XXXXXX")"
  cat > "$tmp_file" <<'PY'
#!/usr/bin/env python3
import argparse
import hmac
import http.client
import http.server
import pathlib
import socket
import ssl
import threading
import urllib.parse

http.client._MAXHEADERS = 32

TARGETS = {
    "clash": ("clash-compatible.yaml", "text/yaml; charset=utf-8"),
    "clash-verge": ("clash-compatible.yaml", "text/yaml; charset=utf-8"),
    "clash-compatible": ("clash-compatible.yaml", "text/yaml; charset=utf-8"),
    "stash": ("clash-compatible.yaml", "text/yaml; charset=utf-8"),
    "clash-full": ("clash.yaml", "text/yaml; charset=utf-8"),
    "mihomo": ("clash.yaml", "text/yaml; charset=utf-8"),
    "stable": ("clash-stable.yaml", "text/yaml; charset=utf-8"),
    "clash-stable": ("clash-stable.yaml", "text/yaml; charset=utf-8"),
    "mihomo-stable": ("clash-stable.yaml", "text/yaml; charset=utf-8"),
    "raw": ("raw.txt", "text/plain; charset=utf-8"),
    "base64": ("base64.txt", "text/plain; charset=utf-8"),
    "v2rayn": ("base64.txt", "text/plain; charset=utf-8"),
    "shadowrocket": ("base64.txt", "text/plain; charset=utf-8"),
    "shadowrocket-full": ("base64.txt", "text/plain; charset=utf-8"),
    "html": ("index.html", "text/html; charset=utf-8"),
}

MIHOMO_UA = ("mihomo", "meta")
CLASH_UA = ("clash", "stash", "verge", "flclash")
SHADOWROCKET_UA = ("shadowrocket",)
BASE64_UA = ("v2ray", "v2rayn", "streisand", "nekobox", "hiddify")
BROWSER_UA = ("mozilla", "chrome", "safari", "firefox", "edge", "edg/", "opera")


class LimitedThreadingHTTPServer(http.server.ThreadingHTTPServer):
    daemon_threads = True
    request_queue_size = 64
    allow_reuse_address = True
    ssl_context = None

    def __init__(self, server_address, RequestHandlerClass, ssl_context=None):
        self.ssl_context = ssl_context
        self.connection_slots = threading.BoundedSemaphore(64)
        super().__init__(server_address, RequestHandlerClass)

    def get_request(self):
        request, client_address = super().get_request()
        request.settimeout(15)
        return request, client_address

    def process_request(self, request, client_address):
        if not self.connection_slots.acquire(blocking=False):
            self.close_request(request)
            return
        try:
            super().process_request(request, client_address)
        except Exception:
            self.close_request(request)
            self.connection_slots.release()
            raise

    def process_request_thread(self, request, client_address):
        wrapped = request
        try:
            if self.ssl_context is not None:
                try:
                    wrapped.settimeout(15)
                    wrapped = self.ssl_context.wrap_socket(wrapped, server_side=True)
                    wrapped.settimeout(15)
                except (ssl.SSLError, OSError):
                    self.close_request(wrapped)
                    return
            super().process_request_thread(wrapped, client_address)
        finally:
            self.connection_slots.release()


class DualStackThreadingHTTPServer(LimitedThreadingHTTPServer):
    address_family = socket.AF_INET6

    def server_bind(self):
        if hasattr(socket, "IPV6_V6ONLY"):
            self.socket.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 0)
        super().server_bind()


class SubscriptionHandler(http.server.BaseHTTPRequestHandler):
    root = pathlib.Path(".")
    sub_path = ""
    server_version = ""
    sys_version = ""

    def version_string(self):
        return ""

    def log_message(self, fmt, *args):
        return

    def _send_security_headers(self):
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Referrer-Policy", "no-referrer")

    def _send_not_found(self, head_only=False):
        body = b"Not Found\n"
        self.send_response(404)
        self.send_header("Content-Type", "text/plain; charset=utf-8")
        self._send_security_headers()
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if not head_only:
            self.wfile.write(body)

    def _serve(self, head_only=False):
        parsed = urllib.parse.urlsplit(self.path)
        normalized_path = parsed.path.strip("/")
        if not self.sub_path or not hmac.compare_digest(normalized_path, self.sub_path):
            self._send_not_found(head_only=head_only)
            return

        query = urllib.parse.parse_qs(parsed.query)
        target = (query.get("target", [""])[0] or "").lower()
        if not target:
            target = self.detect_target()

        filename, content_type = TARGETS.get(target, TARGETS["base64"])
        file_path = self.root / filename
        try:
            if target in ("clash", "clash-verge", "clash-compatible", "stash") and not file_path.is_file():
                filename, content_type = TARGETS["clash-full"]
                file_path = self.root / filename
            if not file_path.is_file():
                self._send_not_found(head_only=head_only)
                return
            data = file_path.read_bytes()
        except OSError:
            self._send_not_found(head_only=head_only)
            return

        self.send_response(200)
        self.send_header("Content-Type", content_type)
        self._send_security_headers()
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        if not head_only:
            self.wfile.write(data)

    def do_GET(self):
        self._serve(head_only=False)

    def do_HEAD(self):
        self._serve(head_only=True)

    def detect_target(self):
        ua = self.headers.get("User-Agent", "").lower()
        if any(item in ua for item in MIHOMO_UA):
            return "mihomo"
        if any(item in ua for item in CLASH_UA):
            return "clash"
        if any(item in ua for item in SHADOWROCKET_UA):
            return "shadowrocket-full"
        if any(item in ua for item in BASE64_UA):
            return "base64"
        if any(item in ua for item in BROWSER_UA):
            return "html"
        return "base64"


def make_http_server(host, port, ssl_context=None):
    if ":" in host:
        try:
            return DualStackThreadingHTTPServer((host, port), SubscriptionHandler, ssl_context=ssl_context)
        except OSError:
            if host == "::":
                return LimitedThreadingHTTPServer(("0.0.0.0", port), SubscriptionHandler, ssl_context=ssl_context)
            raise
    return LimitedThreadingHTTPServer((host, port), SubscriptionHandler, ssl_context=ssl_context)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--host", default="::")
    parser.add_argument("--port", type=int, required=True)
    path_group = parser.add_mutually_exclusive_group(required=True)
    path_group.add_argument("--path")
    path_group.add_argument("--path-file")
    parser.add_argument("--dir", required=True)
    parser.add_argument("--cert", required=True)
    parser.add_argument("--key", required=True)
    args = parser.parse_args()

    if args.path_file:
        sub_path = pathlib.Path(args.path_file).read_text(encoding="utf-8").strip().strip("/")
    else:
        sub_path = args.path.strip("/")
    if not sub_path:
        raise SystemExit("subscription path is empty")

    SubscriptionHandler.root = pathlib.Path(args.dir)
    SubscriptionHandler.sub_path = sub_path

    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.minimum_version = ssl.TLSVersion.TLSv1_2
    if hasattr(ssl, "OP_NO_COMPRESSION"):
        context.options |= ssl.OP_NO_COMPRESSION
    context.load_cert_chain(args.cert, args.key)

    httpd = make_http_server(args.host, args.port, ssl_context=context)
    httpd.serve_forever()


if __name__ == "__main__":
    main()
PY
  chmod 0755 "$tmp_file"
  mv -f -- "$tmp_file" "$SUB_SERVER_SCRIPT"
}

prepare_subscription_permissions() {
  if acct_ensure_group_created "$SUB_SERVICE_GROUP"; then
    SUB_SERVICE_GROUP_CREATED="1"
  fi
  if acct_ensure_user_created "$SUB_SERVICE_USER" "$SUB_SERVICE_GROUP" /nonexistent; then
    SUB_SERVICE_USER_CREATED="1"
  fi
  state_dir_allow_service_traversal
  mkdir -p "$SUBSCRIPTION_DIR"
  chown -R "root:${SUB_SERVICE_GROUP}" "$SUBSCRIPTION_DIR"
  find "$SUBSCRIPTION_DIR" -type d -exec chmod 0750 {} +
  find "$SUBSCRIPTION_DIR" -type f -exec chmod 0640 {} +
  apply_ssl_key_permissions
}

write_subscription_service() {
  svc_require_units || return 1
  local argo_after="" argo_wants=""

  if has_argo_install; then
    install_self_script
    argo_after=" ${ARGO_SERVICE}"
    argo_wants=" ${ARGO_SERVICE}"
  fi

  cat > "${UNIT_DIR}/${SUB_SERVICE}" <<EOF
[Unit]
Description=${APP_NAME} smart subscription service
After=network-online.target${argo_after}
Wants=network-online.target${argo_wants}

[Service]
Type=simple
User=${SUB_SERVICE_USER}
Group=${SUB_SERVICE_GROUP}
UMask=0027
ExecStart=${PYTHON_BIN} ${SUB_SERVER_SCRIPT} --host :: --port ${SUB_PORT} --path-file ${SUB_PATH_FILE} --dir ${SUBSCRIPTION_DIR} --cert ${SSL_DIR}/fullchain.cer --key ${SSL_DIR}/private.key
Restart=on-failure
RestartSec=5s
NoNewPrivileges=true
PrivateTmp=true
PrivateDevices=true
ProtectHome=true
ProtectSystem=strict
ProtectControlGroups=true
ProtectKernelModules=true
ProtectKernelTunables=true
ProtectKernelLogs=true
CapabilityBoundingSet=
LockPersonality=true
MemoryDenyWriteExecute=true
RestrictRealtime=true
RestrictSUIDSGID=true
RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6
SystemCallArchitectures=native
TasksMax=128
MemoryMax=256M
ReadOnlyPaths=${SUB_SERVER_SCRIPT} ${SUBSCRIPTION_DIR} ${SSL_DIR}

[Install]
WantedBy=multi-user.target
EOF
}

build_subscription_payload_files() {
  local tmp_b64="" tmp_path=""
  mkdir -p "$SUBSCRIPTION_DIR"

  if has_argo_install && [[ "${SUB_ARGO_PRE_RESOLVED:-0}" != "1" ]]; then
    ensure_argo_quick_service
    resolve_argo_domain "0" || true
  fi

  if ! SUB_ARGO_PRE_RESOLVED=1 write_uri_subscription_raw "$SUB_URI_RAW_TXT"; then
    rm -f "$SUB_URI_RAW_TXT" "$SUB_URI_B64_TXT" "$SUB_CLASH_YAML" "$SUB_CLASH_COMPAT_YAML" "$SUB_CLASH_STABLE_YAML" "$SUB_INDEX_HTML" "$SUB_PATH_FILE"
    return 1
  fi

  tmp_b64="$(mktemp "${SUB_URI_B64_TXT}.tmp.XXXXXX")"
  base64 -w 0 < "$SUB_URI_RAW_TXT" > "$tmp_b64"
  chmod 0640 "$tmp_b64"
  mv -f -- "$tmp_b64" "$SUB_URI_B64_TXT"

  if [[ -n "${SUB_PATH:-}" ]]; then
    tmp_path="$(mktemp "${SUB_PATH_FILE}.tmp.XXXXXX")"
    printf '%s\n' "$SUB_PATH" > "$tmp_path"
    chmod 0640 "$tmp_path"
    mv -f -- "$tmp_path" "$SUB_PATH_FILE"
  fi

  SUB_ARGO_PRE_RESOLVED=1 build_subscription_clash_yaml
  SUB_ARGO_PRE_RESOLVED=1 build_subscription_clash_compatible_yaml || true
  SUB_ARGO_PRE_RESOLVED=1 build_subscription_clash_stable_yaml || true
  build_subscription_index_html
}

install_subscription_service() {
  if ! cert_matches_domain || ! cert_is_currently_valid; then
    yellow "订阅服务需要可用域名证书，已跳过 HTTPS 订阅服务。"
    return 0
  fi

  svc_stop "$SUB_SERVICE" >/dev/null 2>&1 || true
  ensure_dual_stack_ipv6_bind

  if [[ -z "${SUB_PORT:-}" ]]; then
    pick_subscription_port
  elif port_in_use "$SUB_PORT"; then
    yellow "订阅端口 ${SUB_PORT} 已被占用，重新选择随机高位端口。"
    pick_subscription_port
  fi

  if [[ -z "${SUB_PATH:-}" ]]; then
    generate_subscription_path
  fi

  SUB_ENABLED="1"
  if ! build_subscription_payload_files; then
    yellow "当前没有可发布的订阅内容，已跳过 HTTPS 订阅服务。"
    SUB_ENABLED="0"
    return 0
  fi
  write_subscription_server_script
  prepare_subscription_permissions
  write_subscription_service
  svc_daemon_reload
  svc_enable "$SUB_SERVICE" >/dev/null 2>&1 || true
  svc_restart "$SUB_SERVICE"
  verify_subscription_service
}

ensure_subscription_service() {
  if has_subscription_service; then
    refresh_subscription_service
  else
    install_subscription_service
  fi
}

verify_subscription_service() {
  local attempt
  if ! has_subscription_service; then
    return 0
  fi
  for attempt in $(seq 1 10); do
    if svc_is_active "$SUB_SERVICE" \
      && curl --proto '=https' --proto-redir '=https' --tlsv1.2 -fsS --max-time 5 \
        --resolve "${DOMAIN}:${SUB_PORT}:127.0.0.1" \
        -o /dev/null "https://${DOMAIN}:${SUB_PORT}/${SUB_PATH}?target=raw" 2>/dev/null; then
      return 0
    fi
    sleep 1
  done
  if ! svc_is_active "$SUB_SERVICE"; then
    red "订阅服务启动后未保持 active。"
  else
    red "订阅服务本机 HTTPS 健康检查失败。"
  fi
  svc_logs -u "$SUB_SERVICE" --no-pager -n 30 >&2 || true
  return 1
}

refresh_subscription_service() {
  if ! has_subscription_service; then
    build_combined_subscription_files || true
    return 0
  fi

  if build_subscription_payload_files; then
    write_subscription_server_script
    prepare_subscription_permissions
    write_subscription_service
    svc_daemon_reload
    svc_enable "$SUB_SERVICE" >/dev/null 2>&1 || true
    svc_restart "$SUB_SERVICE"
    build_combined_subscription_files || true
    verify_subscription_service
  else
    yellow "已无可用节点，关闭智能订阅服务。"
    svc_disable_now "$SUB_SERVICE" >/dev/null 2>&1 || true
    rm -rf "$SUBSCRIPTION_DIR"
    SUB_ENABLED="0"
    SUB_PORT=""
    SUB_PATH=""
    save_state
    build_combined_subscription_files || true
  fi
}

install_cloudflared_binary() {
  local asset tmp_dir url info expected pending version_line help_output current_sha

  if [[ "${CLOUDFLARED_BINARY_VERIFIED:-0}" == "1" && -x "$CLOUDFLARED_BIN" ]]; then
    return 0
  fi

  info="$(cloudflared_asset_info)" || {
    red "当前架构不受支持，或自定义 CLOUDFLARED_VERSION 时未提供 CLOUDFLARED_SHA256。"
    return 1
  }
  read -r asset expected <<< "$info"

  if [[ -x "$CLOUDFLARED_BIN" ]]; then
    current_sha="$(sha256sum "$CLOUDFLARED_BIN" 2>/dev/null | awk '{print tolower($1)}' || true)"
    if [[ -n "$current_sha" && "$current_sha" == "${expected,,}" ]]; then
      CLOUDFLARED_BINARY_VERIFIED="1"
      return 0
    fi
  fi

  tmp_dir="$(mktemp -d)"
  url="https://github.com/cloudflare/cloudflared/releases/download/${CLOUDFLARED_VERSION}/${asset}"

  yellow "正在下载并校验 cloudflared ${CLOUDFLARED_VERSION}: ${asset}"
  if ! curl_fsSL "$url" -o "${tmp_dir}/cloudflared" \
    || ! verify_sha256 "${tmp_dir}/cloudflared" "$expected" "cloudflared ${CLOUDFLARED_VERSION}"; then
    rm -rf "$tmp_dir"
    return 1
  fi
  chmod 0755 "${tmp_dir}/cloudflared"
  version_line="$("${tmp_dir}/cloudflared" version | head -n 1 || true)"
  [[ "$version_line" == *"${CLOUDFLARED_VERSION}"* ]] || {
    rm -rf "$tmp_dir"
    red "cloudflared 二进制版本与固定版本不一致。"
    return 1
  }
  help_output="$("${tmp_dir}/cloudflared" tunnel run --help 2>&1 || true)"
  grep -F -- "--token-file" <<< "$help_output" >/dev/null || {
    rm -rf "$tmp_dir"
    red "cloudflared 缺少所需的 --token-file 支持。"
    return 1
  }
  pending="${CLOUDFLARED_BIN}.new.$$"
  [[ ! -e "$pending" && ! -L "$pending" ]] || { rm -rf "$tmp_dir"; red "cloudflared 暂存路径冲突"; return 1; }
  if ! (
    trap 'rm -f -- "$pending"; rm -rf -- "$tmp_dir"' EXIT INT TERM HUP
    install -m 0755 "${tmp_dir}/cloudflared" "$pending"
    mv -Tf "$pending" "$CLOUDFLARED_BIN"
  ); then
    red "cloudflared 原子安装失败。"
    return 1
  fi

  CLOUDFLARED_BINARY_VERIFIED="1"
  "$CLOUDFLARED_BIN" version | head -n 1 || true
}

generate_argo_identity() {
  ARGO_UUID="$(cat /proc/sys/kernel/random/uuid)"
  ARGO_WS_PATH="/argo-$(openssl rand -hex 8)"
  if [[ -z "${ARGO_LOCAL_PORT:-}" ]]; then
    if argo_is_named_tunnel; then
      pick_argo_local_port "$ARGO_NAMED_DEFAULT_LOCAL_PORT"
    else
      pick_argo_local_port
    fi
  fi
  if argo_is_named_tunnel; then
    ARGO_DOMAIN="$ARGO_FIXED_DOMAIN"
  else
    ARGO_DOMAIN=""
  fi
  ARGO_PROTOCOL="${ARGO_PROTOCOL:-http2}"
  ARGO_EDGE_IP_VERSION="${ARGO_EDGE_IP_VERSION:-auto}"
  normalize_argo_tuning
}

argo_sanitize_token_input() {
  local raw="${1:-}"
  raw="$(printf '%s' "$raw" | tr -d '\r\n' | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')"
  # Allow pasting the full command copied from Cloudflare Zero Trust dashboard:
  #   [sudo] cloudflared service install <TOKEN>
  raw="$(printf '%s' "$raw" | sed -E 's/^(sudo[[:space:]]+)?(cloudflared[[:space:]]+)?service[[:space:]]+install[[:space:]]+//')"
  raw="$(printf '%s' "$raw" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')"
  printf '%s' "$raw"
}

argo_is_valid_token() {
  local token="${1:-}"
  [[ ${#token} -ge 32 && ${#token} -le 4096 ]] || return 1
  [[ "$token" =~ ^[A-Za-z0-9._+/=-]+$ ]]
}

prompt_argo_tunnel_config() {
  local mode_choice="" raw_domain="" fixed_domain="" raw_token="" token="" default_mode="1"

  if argo_is_named_tunnel; then
    default_mode="2"
  fi

  echo
  echo "请选择 Argo 隧道模式："
  echo "  1) Quick Tunnel（免 Cloudflare 账号，随机 trycloudflare.com，重启后域名可能变化）"
  echo "  2) Fixed / Named Tunnel（绑定自有域名，需 Cloudflare Zero Trust Tunnel Token）"
  read -r -p "请选择 [1-2，默认 ${default_mode}]: " mode_choice || return 1
  mode_choice="${mode_choice:-$default_mode}"

  case "$mode_choice" in
    2)
      if ! systemd_supports_credentials; then
        red "Fixed / Named Argo Tunnel 需要 systemd >= 247（LoadCredential 安全传参）。"
        red "当前系统不支持 LoadCredential，无法启用固定隧道。"
        return 1
      fi
      while true; do
        read -r -p "请输入 Cloudflare Tunnel 绑定的固定域名（如 argo.example.com）: " raw_domain || return 1
        fixed_domain="$(normalize_argo_host "$raw_domain")"
        if [[ -z "$fixed_domain" ]] || ! chain_is_valid_sni "$fixed_domain"; then
          red "域名格式无效，请重新输入。"
          continue
        fi
        if [[ "$fixed_domain" == *.trycloudflare.com ]]; then
          red "固定隧道不能使用 trycloudflare.com 临时域名，请输入自有域名。"
          continue
        fi
        break
      done

      while true; do
        read -r -s -p "请输入 Cloudflare Tunnel Token（可粘贴整条 cloudflared service install 命令，输入隐藏）: " raw_token || { echo; return 1; }
        echo
        token="$(argo_sanitize_token_input "$raw_token")"
        if ! argo_is_valid_token "$token"; then
          red "Tunnel Token 格式无效（应为 Base64/JWT 字符且不含空格），请重新输入。"
          continue
        fi
        break
      done

      ARGO_TUNNEL_MODE="named"
      ARGO_FIXED_DOMAIN="$fixed_domain"
      ARGO_DOMAIN="$fixed_domain"
      ARGO_TUNNEL_TOKEN="$token"
      if [[ -z "${ARGO_LOCAL_PORT:-}" ]]; then
        pick_argo_local_port "$ARGO_NAMED_DEFAULT_LOCAL_PORT"
      fi
      normalize_argo_tuning
      green "Argo：已配置 Fixed / Named Tunnel（域名：${ARGO_FIXED_DOMAIN}）"
      yellow "请确认 Cloudflare Zero Trust -> Tunnels -> Public Hostname 将 ${ARGO_FIXED_DOMAIN} 指向：http://127.0.0.1:${ARGO_LOCAL_PORT}"
      ;;
    *)
      ARGO_TUNNEL_MODE="quick"
      ARGO_FIXED_DOMAIN=""
      ARGO_TUNNEL_TOKEN=""
      ARGO_DOMAIN=""
      normalize_argo_tuning
      yellow "Argo：使用 Cloudflare Quick Tunnel（免账号，trycloudflare.com 重启可能变化）。"
      ;;
  esac
}

switch_argo_tunnel_mode() {
  require_root

  if ! load_state || ! has_argo_install; then
    red "未检测到 Argo 安装记录"
    return 1
  fi

  prompt_argo_tunnel_config || return 1
  normalize_argo_edge_server
  normalize_argo_edge_sni

  backup_existing_files
  arm_auto_rollback
  write_sing_box_config
  write_argo_service
  svc_daemon_reload
  svc_enable "$ARGO_SERVICE" >/dev/null 2>&1 || true
  enable_argo_refresh_automation
  svc_restart "$ARGO_SERVICE"
  refresh_argo_domain || true
  build_argo_share_files "0" || true
  save_state
  refresh_subscription_service
  disarm_auto_rollback

  green "Argo 隧道模式已切换为：${ARGO_TUNNEL_MODE}${ARGO_FIXED_DOMAIN:+ (${ARGO_FIXED_DOMAIN})}"
  show_argo_node_info
}

normalize_argo_tuning() {
  case "${ARGO_PROTOCOL:-http2}" in
    quic|http2|auto) ;;
    *) ARGO_PROTOCOL="http2" ;;
  esac

  case "${ARGO_EDGE_IP_VERSION:-auto}" in
    4|6|auto) ;;
    *) ARGO_EDGE_IP_VERSION="auto" ;;
  esac
}

wait_tcp_endpoint() {
  local attempts="${3:-45}" host="${1:-}" port="${2:-}"

  [[ -n "$host" && -n "$port" ]] || return 1

  for _ in $(seq 1 "$attempts"); do
    # $1 and $2 intentionally belong to the inner Bash process.
    # shellcheck disable=SC2016
    if timeout 1 bash -c ':</dev/tcp/"$1"/"$2"' _ "$host" "$port" >/dev/null 2>&1; then
      return 0
    fi
    sleep 1
  done

  return 1
}

systemd_supports_credentials() {
  # Kept as a named wrapper because the Argo Named Tunnel path relies on
  # LoadCredential, which only exists on systemd >= 247.
  svc_supports_credentials
}

write_argo_service() {
  svc_require_units || return 1
  local description edge_arg="" exec_start credential_directive="" token_tmp=""
  normalize_argo_tuning
  normalize_argo_tunnel_state
  if argo_is_named_tunnel && ! systemd_supports_credentials; then
    red "Named Argo 需要 systemd 247 或更高版本，以安全使用 LoadCredential。"
    red "当前系统不支持安全凭据传递，已拒绝安装/切换；不会降级为命令行 Token 或普通环境变量。"
    return 1
  fi
  apply_state_dir_permissions
  if acct_ensure_group_created "$ARGO_SERVICE_GROUP"; then
    ARGO_SERVICE_GROUP_CREATED="1"
  fi
  if acct_ensure_user_created "$ARGO_SERVICE_USER" "$ARGO_SERVICE_GROUP" "$ARGO_STATE_DIR"; then
    ARGO_SERVICE_USER_CREATED="1"
  fi
  install -d -m 0700 -o "$ARGO_SERVICE_USER" -g "$ARGO_SERVICE_GROUP" "$ARGO_STATE_DIR"
  rm -f "${STATE_DIR}/argo.env" "$ARGO_BOOT_LOG"
  install_self_script

  if [[ "${ARGO_EDGE_IP_VERSION:-auto}" != "auto" ]]; then
    edge_arg=" --edge-ip-version ${ARGO_EDGE_IP_VERSION}"
  fi

  if argo_is_named_tunnel; then
    description="${APP_NAME} Cloudflare Named Tunnel"
    token_tmp="$(mktemp "${STATE_DIR}/.argo-token.XXXXXX")"
    chmod 0600 "$token_tmp"
    printf '%s\n' "$ARGO_TUNNEL_TOKEN" > "$token_tmp"
    mv -f "$token_tmp" "$ARGO_TOKEN_FILE"
    credential_directive="LoadCredential=argo-token:${ARGO_TOKEN_FILE}"
    exec_start="${CLOUDFLARED_BIN} tunnel --no-autoupdate --protocol ${ARGO_PROTOCOL:-http2}${edge_arg} --loglevel info run --token-file %d/argo-token"
  else
    rm -f "$ARGO_TOKEN_FILE"
    description="${APP_NAME} Cloudflare Quick Tunnel"
    exec_start="${CLOUDFLARED_BIN} tunnel --no-autoupdate --protocol ${ARGO_PROTOCOL:-http2}${edge_arg} --loglevel info --url http://127.0.0.1:${ARGO_LOCAL_PORT}"
  fi

  cat > "${UNIT_DIR}/${ARGO_SERVICE}" <<EOF
[Unit]
Description=${description}
After=network-online.target ${SING_BOX_SERVICE}
Wants=network-online.target ${SING_BOX_SERVICE}

[Service]
Type=simple
User=${ARGO_SERVICE_USER}
Group=${ARGO_SERVICE_GROUP}
TimeoutStartSec=180s
ExecStartPre=${BASH_BIN} ${INSTALL_SCRIPT} --wait-tcp 127.0.0.1 ${ARGO_LOCAL_PORT} 45
Environment=HOME=${ARGO_STATE_DIR}
StateDirectory=${ARGO_STATE_NAME}
StateDirectoryMode=0700
${credential_directive}
ExecStart=${exec_start}
ExecStartPost=+${SYSTEMCTL_BIN} --no-block start ${ARGO_REFRESH_SERVICE}
StandardOutput=journal
StandardError=journal
Restart=always
RestartSec=5s
UMask=0077
NoNewPrivileges=true
PrivateTmp=true
PrivateDevices=true
ProtectSystem=strict
ProtectHome=true
ProtectControlGroups=true
ProtectKernelModules=true
ProtectKernelTunables=true
ProtectKernelLogs=true
CapabilityBoundingSet=
AmbientCapabilities=
LockPersonality=true
MemoryDenyWriteExecute=true
RestrictRealtime=true
RestrictSUIDSGID=true
RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6
SystemCallArchitectures=native
TasksMax=256
MemoryMax=512M

[Install]
WantedBy=multi-user.target
EOF

  write_argo_refresh_units
}

write_argo_refresh_units() {
  svc_require_units || return 1
  install_self_script || true

  cat > "${UNIT_DIR}/${ARGO_REFRESH_SERVICE}" <<EOF
[Unit]
Description=${APP_NAME} refresh Argo domain and subscription
After=network-online.target ${SING_BOX_SERVICE} ${ARGO_SERVICE}
Wants=network-online.target ${ARGO_SERVICE}

[Service]
Type=oneshot
TimeoutStartSec=240s
ExecStart=${BASH_BIN} ${INSTALL_SCRIPT} --refresh-argo-subscription systemd

[Install]
WantedBy=multi-user.target
EOF

  cat > "${UNIT_DIR}/${ARGO_REFRESH_TIMER}" <<EOF
[Unit]
Description=${APP_NAME} periodic Argo subscription refresh

[Timer]
OnBootSec=5s
OnUnitActiveSec=10min
AccuracySec=15s
Persistent=true
Unit=${ARGO_REFRESH_SERVICE}

[Install]
WantedBy=timers.target
EOF

  rm -f "${UNIT_DIR}/${ARGO_REFRESH_PATH}"
}

enable_argo_refresh_automation() {
  svc_disable_now "$ARGO_REFRESH_PATH" >/dev/null 2>&1 || true
  svc_enable "$ARGO_REFRESH_SERVICE" "$ARGO_REFRESH_TIMER" >/dev/null 2>&1 || true
  svc_restart "$ARGO_REFRESH_TIMER" >/dev/null 2>&1 || true
}

argo_service_needs_rewrite() {
  local service_file="${UNIT_DIR}/${ARGO_SERVICE}" file_token=""

  normalize_argo_tunnel_state
  [[ -f "$service_file" ]] || return 0
  svc_is_active "$ARGO_SERVICE" || return 0
  if argo_is_named_tunnel; then
    grep -Fq -- "LoadCredential=argo-token:${ARGO_TOKEN_FILE}" "$service_file" || return 0
    grep -Fq -- " run --token-file %d/argo-token" "$service_file" || return 0
    grep -Fq -- " run --token " "$service_file" && return 0
    [[ -f "$ARGO_TOKEN_FILE" && ! -L "$ARGO_TOKEN_FILE" ]] || return 0
    [[ "$(stat -c '%a' "$ARGO_TOKEN_FILE" 2>/dev/null || true)" == "600" ]] || return 0
    file_token="$(head -n 1 "$ARGO_TOKEN_FILE" 2>/dev/null | tr -d '\r\n' || true)"
    [[ -n "$file_token" && "$file_token" == "$ARGO_TUNNEL_TOKEN" ]] || return 0
    grep -Fq -- "--url http://127.0.0.1:" "$service_file" && return 0
  else
    grep -Fq -- "--url http://127.0.0.1:${ARGO_LOCAL_PORT}" "$service_file" || return 0
    grep -Fq -- "LoadCredential=" "$service_file" && return 0
  fi
  grep -Fq -- "--protocol ${ARGO_PROTOCOL:-http2}" "$service_file" || return 0
  grep -Fq -- "--logfile " "$service_file" && return 0
  grep -Fq -- "StandardOutput=append:" "$service_file" && return 0
  grep -Fq -- "ExecStartPre=${BASH_BIN} ${INSTALL_SCRIPT} --wait-tcp 127.0.0.1 ${ARGO_LOCAL_PORT} 45" "$service_file" || return 0
  grep -Fq -- "Environment=HOME=${ARGO_STATE_DIR}" "$service_file" || return 0
  grep -Fq -- "User=${ARGO_SERVICE_USER}" "$service_file" || return 0
  grep -Fq -- "StandardOutput=journal" "$service_file" || return 0
  grep -Fq -- "StandardError=journal" "$service_file" || return 0
  grep -Fq -- " --no-block start ${ARGO_REFRESH_SERVICE}" "$service_file" || return 0
  [[ -f "${UNIT_DIR}/${ARGO_REFRESH_SERVICE}" ]] || return 0
  [[ -f "${UNIT_DIR}/${ARGO_REFRESH_TIMER}" ]] || return 0
  if [[ "${ARGO_EDGE_IP_VERSION:-auto}" != "auto" ]]; then
    grep -Fq -- "--edge-ip-version ${ARGO_EDGE_IP_VERSION}" "$service_file" || return 0
  else
    grep -Fq -- "--edge-ip-version " "$service_file" && return 0
  fi
  return 1
}

ensure_argo_quick_service() {
  if [[ "${ARGO_SKIP_SERVICE_ENSURE:-0}" == "1" ]]; then
    return 0
  fi

  if [[ "$(svc_active_state "$ARGO_SERVICE" 2>/dev/null || true)" == "activating" ]]; then
    return 0
  fi

  if argo_service_needs_rewrite; then
    yellow "检测到 Argo 服务配置需要刷新，正在重写 systemd 单元。"
    write_argo_service
    svc_daemon_reload
    svc_enable "$ARGO_SERVICE" >/dev/null 2>&1 || true
    enable_argo_refresh_automation
    svc_restart "$ARGO_SERVICE"
    ARGO_DOMAIN=""
    refresh_argo_domain || true
  fi
}

extract_argo_domain_from_text() {
  grep -Eo 'https?://[A-Za-z0-9-]+\.trycloudflare\.com|[A-Za-z0-9-]+\.trycloudflare\.com' \
    | sed -E 's#^https?://##' \
    | tail -n 1
}

read_argo_domain_from_journal() {
  local found
  found="$(svc_logs "$@" --no-pager 2>/dev/null | extract_argo_domain_from_text || true)"
  [[ -n "$found" ]] || return 1
  printf '%s\n' "$found"
}

read_argo_domain_from_service_status() {
  local found
  found="$(svc_status "$ARGO_SERVICE" --no-pager -l 2>/dev/null | extract_argo_domain_from_text || true)"
  [[ -n "$found" ]] || return 1
  printf '%s\n' "$found"
}

read_argo_domain_from_logfile() {
  local found

  [[ -f "$ARGO_BOOT_LOG" ]] || return 1
  found="$(extract_argo_domain_from_text < "$ARGO_BOOT_LOG" || true)"
  [[ -n "$found" ]] || return 1
  printf '%s\n' "$found"
}

read_argo_domain_from_existing_files() {
  local found

  found="$(read_argo_domain_from_logfile || true)"
  if [[ -n "$found" ]]; then
    printf '%s\n' "$found"
    return 0
  fi

  if [[ -f "$ARGO_SUB_RAW_TXT" ]]; then
    found="$(extract_argo_domain_from_text < "$ARGO_SUB_RAW_TXT" || true)"
    if [[ -n "$found" ]]; then
      printf '%s\n' "$found"
      return 0
    fi
  fi

  if [[ -f "$ARGO_SHARE_TXT" ]]; then
    found="$(extract_argo_domain_from_text < "$ARGO_SHARE_TXT" || true)"
    if [[ -n "$found" ]]; then
      printf '%s\n' "$found"
      return 0
    fi
  fi

  return 1
}

resolve_argo_domain() {
  local allow_existing_fallback="${1:-1}" found max_attempts="${2:-}"

  if [[ -z "$max_attempts" ]]; then
    if [[ "$allow_existing_fallback" == "1" ]]; then
      max_attempts="2"
    else
      max_attempts="20"
    fi
  fi

  refresh_argo_domain "$max_attempts" || true
  if [[ -z "${ARGO_DOMAIN:-}" && "$allow_existing_fallback" == "1" ]]; then
    found="$(read_argo_domain_from_existing_files || true)"
    if [[ -n "$found" ]]; then
      ARGO_DOMAIN="$found"
    fi
  fi

  [[ -n "${ARGO_DOMAIN:-}" ]]
}

refresh_argo_domain() {
  local active_since found invocation_id max_attempts="${1:-20}"

  if argo_is_named_tunnel; then
    ARGO_DOMAIN="$ARGO_FIXED_DOMAIN"
    return 0
  fi

  invocation_id="$(svc_show_property InvocationID "$ARGO_SERVICE")"
  active_since="$(svc_show_property ActiveEnterTimestamp "$ARGO_SERVICE")"

  for _ in $(seq 1 "$max_attempts"); do
    found=""

    found="$(read_argo_domain_from_logfile || true)"

    if [[ -n "$invocation_id" && "$invocation_id" != "n/a" ]]; then
      if [[ -z "$found" ]]; then
        found="$(read_argo_domain_from_journal -u "$ARGO_SERVICE" "_SYSTEMD_INVOCATION_ID=${invocation_id}" || true)"
      fi
    fi

    if [[ -z "$found" && -n "$active_since" && "$active_since" != "n/a" ]]; then
      found="$(read_argo_domain_from_journal -u "$ARGO_SERVICE" --since "$active_since" || true)"
    fi

    if [[ -z "$found" ]]; then
      found="$(read_argo_domain_from_service_status || true)"
    fi

    if [[ -n "$found" ]]; then
      ARGO_DOMAIN="$found"
      return 0
    fi

    sleep 2
  done

  ARGO_DOMAIN=""
  return 1
}

measure_argo_latency_ms() {
  local samples="${1:-2}" result status seconds ms best=""

  if [[ -z "${ARGO_DOMAIN:-}" ]]; then
    return 1
  fi

  for _ in $(seq 1 "$samples"); do
    result="$(curl --proto '=https' --proto-redir '=https' --tlsv1.2 -o /dev/null -sS --connect-timeout 3 --max-time 8 \
      -w '%{http_code} %{time_total}' "https://${ARGO_DOMAIN}/" 2>/dev/null || true)"
    read -r status seconds <<< "$result"
    if [[ "$status" =~ ^[0-9]{3}$ && "$seconds" =~ ^[0-9]+([.][0-9]+)?$ ]] && argo_edge_status_is_reachable "$status"; then
      ms="$(awk -v t="$seconds" 'BEGIN { printf "%d", (t * 1000) + 0.5 }')"
      if [[ -z "$best" || "$ms" -lt "$best" ]]; then
        best="$ms"
      fi
    fi
    sleep 1
  done

  [[ -n "$best" ]] || return 1
  printf '%s\n' "$best"
}

validate_argo_https_reachable() {
  local status

  if [[ -z "${ARGO_DOMAIN:-}" ]]; then
    return 1
  fi

  status="$(curl --proto '=https' --proto-redir '=https' --tlsv1.2 -sS --connect-timeout 3 --max-time 8 \
    -o /dev/null -w '%{http_code}' "https://${ARGO_DOMAIN}/" 2>/dev/null || true)"

  argo_edge_status_is_reachable "$status"
}

wait_argo_https_reachable() {
  local attempts="${1:-8}"

  for _ in $(seq 1 "$attempts"); do
    if validate_argo_https_reachable; then
      return 0
    fi
    sleep 2
  done

  return 1
}

restart_argo_with_tuning() {
  local protocol="$1" edge_ip_version="$2" domain_attempts="${3:-20}"

  ARGO_PROTOCOL="$protocol"
  ARGO_EDGE_IP_VERSION="$edge_ip_version"
  normalize_argo_tuning
  ARGO_DOMAIN=""

  write_argo_service
  svc_daemon_reload
  enable_argo_refresh_automation
  svc_restart "$ARGO_SERVICE"
  refresh_argo_domain "$domain_attempts"
}

build_argo_share_files() {
  local allow_existing_fallback="${1:-1}" mode_note tunnel_label uri client_sni

  resolve_argo_domain "$allow_existing_fallback" || true

  if [[ -z "${ARGO_DOMAIN:-}" ]]; then
    if argo_is_named_tunnel; then
      yellow "固定 Argo 域名为空，请检查安装状态。"
    else
      yellow "暂未从 cloudflared 日志中获取到 Argo 域名。"
    fi
    if [[ "$allow_existing_fallback" != "1" ]]; then
      rm -f "$ARGO_SHARE_TXT" "$ARGO_SUB_RAW_TXT" "$ARGO_SUB_B64_TXT" "$ARGO_QR_PNG"
    fi
    return 1
  fi

  normalize_argo_edge_server
  if ! uri="$(argo_uri)"; then
    yellow "未能确定 Argo 客户端的 SNI / Host，已跳过分享文件生成。"
    return 1
  fi
  client_sni="$(argo_client_sni)"
  if argo_is_named_tunnel; then
    tunnel_label="Cloudflare Named Tunnel"
    if [[ "$ARGO_EDGE_SNI_MODE" == "fixed" && "$ARGO_EDGE_SNI" != "$ARGO_DOMAIN" ]]; then
      mode_note="客户端连接地址为 ${ARGO_EDGE_SERVER}:443；SNI / Host 使用自定义固定域名 ${client_sni}。"
    else
      mode_note="客户端连接地址为 ${ARGO_EDGE_SERVER}:443；SNI / Host 使用固定域名 ${client_sni}。"
    fi
  else
    tunnel_label="Cloudflare Quick Tunnel"
    mode_note="客户端连接地址为 ${ARGO_EDGE_SERVER}:443；SNI / Host 使用当前 Quick Tunnel 域名 ${client_sni}。"
  fi

  cat > "$ARGO_SHARE_TXT" <<EOF
domain: $DOMAIN
tunnelMode: ${ARGO_TUNNEL_MODE:-quick}
cloudflareTunnel: ${tunnel_label}
tunnelHost: ${ARGO_DOMAIN}
edgeServer: ${ARGO_EDGE_SERVER}
clientSni: ${client_sni}
sniMode: ${ARGO_EDGE_SNI_MODE:-tunnel}
localPort: ${ARGO_LOCAL_PORT}
protocol: ${ARGO_PROTOCOL:-http2}
edgeIpVersion: ${ARGO_EDGE_IP_VERSION:-auto}
uuid: ${ARGO_UUID}
wsPath: ${ARGO_WS_PATH}
client: VLESS over WebSocket + TLS
note: ${mode_note}

=== Argo VLESS-WS URI ===
$uri
EOF

  printf '%s\n' "$uri" > "$ARGO_SUB_RAW_TXT"
  base64 -w 0 < "$ARGO_SUB_RAW_TXT" > "$ARGO_SUB_B64_TXT"
  chmod 0600 "$ARGO_SHARE_TXT" "$ARGO_SUB_RAW_TXT" "$ARGO_SUB_B64_TXT"

  if command -v qrencode >/dev/null 2>&1; then
    printf '%s' "$uri" | qrencode -o "$ARGO_QR_PNG" -t PNG -s 8 -m 2 >/dev/null 2>&1 || true
    [[ -f "$ARGO_QR_PNG" ]] && chmod 0600 "$ARGO_QR_PNG" || true
  fi
}

install_argo_core() {
  install_sing_box
  install_cloudflared_binary
  normalize_argo_tunnel_state
  if [[ "${ARGO_TUNNEL_MODE:-quick}" == "named" ]]; then
    if [[ -z "${ARGO_FIXED_DOMAIN:-}" || -z "${ARGO_TUNNEL_TOKEN:-}" ]]; then
      red "固定 Named Tunnel 缺少固定域名或 Cloudflare Tunnel Token。"
      return 1
    fi
  fi
  generate_argo_identity
  ARGO_ENABLED="1"
  write_sing_box_config
  write_argo_service
  svc_daemon_reload
  svc_enable "$ARGO_SERVICE" >/dev/null 2>&1 || true
  enable_argo_refresh_automation
  svc_restart "$ARGO_SERVICE"

  if ! refresh_argo_domain; then
    if argo_is_named_tunnel; then
      yellow "cloudflared 已启动，但固定域名状态未写入；请检查 Tunnel Token。"
    else
      yellow "cloudflared 已启动，但暂未抓到 trycloudflare.com 域名；稍后可在节点信息里刷新查看。"
    fi
  fi

  build_argo_share_files "0" || true
}

show_argo_node_info() {
  if ! load_state || [[ "${ARGO_ENABLED:-0}" != "1" ]]; then
    red "未检测到 Argo 安装记录"
    return
  fi

  ensure_argo_quick_service
  build_argo_share_files "0" || true
  save_state

  cyan "============== Argo 节点信息 =============="
  echo "[Argo / Cloudflare Tunnel URL]"
  if [[ -f "$ARGO_SUB_RAW_TXT" ]]; then
    sed '/^[[:space:]]*$/d' "$ARGO_SUB_RAW_TXT"
    [[ -f "$ARGO_QR_PNG" ]] && echo "节点二维码 PNG: $ARGO_QR_PNG"
  else
    yellow "暂未获取到 trycloudflare.com 域名，请查看 cloudflared 日志。"
  fi
  cyan "==========================================="
}

apply_argo_tuning() {
  local protocol="$1" edge_ip_version="$2"

  require_root

  if ! load_state || ! has_argo_install; then
    red "未检测到 Argo 安装记录"
    return
  fi

  ARGO_PROTOCOL="$protocol"
  ARGO_EDGE_IP_VERSION="$edge_ip_version"
  normalize_argo_tuning
  ARGO_DOMAIN=""

  yellow "将切换 Argo: protocol=${ARGO_PROTOCOL}, edge-ip-version=${ARGO_EDGE_IP_VERSION}"
  if argo_is_named_tunnel; then
    yellow "固定 Named Tunnel 域名保持为：${ARGO_FIXED_DOMAIN}"
  else
    yellow "Quick Tunnel 重启后会换 trycloudflare.com 域名，客户端需要重新导入新节点。"
  fi

  if ! restart_argo_with_tuning "$protocol" "$edge_ip_version"; then
    yellow "cloudflared 已重启，但暂未抓到 trycloudflare.com 域名；稍后可再次查看节点信息。"
  fi
  build_argo_share_files "0" || true
  save_state
  refresh_subscription_service

  green "Argo 优选参数已切换"
  echo
  show_argo_node_info
}

auto_tune_argo_core() {
  local refresh_sub="${1:-0}" best_edge="" best_ms="" best_protocol="" combo edge ip_label ms old_edge old_protocol protocol
  local combos=(
    "http2 auto"
    "http2 4"
    "http2 6"
  )

  if ! has_argo_install; then
    red "未检测到 Argo 安装记录"
    return 1
  fi

  normalize_argo_tuning
  old_protocol="$ARGO_PROTOCOL"
  old_edge="$ARGO_EDGE_IP_VERSION"

  yellow "开始自动优选 Argo。"
  if argo_is_named_tunnel; then
    yellow "脚本会逐个重启 Cloudflare Named Tunnel 测速，完成后自动保留最低延迟组合。"
  else
    yellow "脚本会逐个重启 Quick Tunnel 测速，完成后自动保留最低延迟组合。"
  fi
  yellow "测速只代表 VPS 到 Cloudflare Tunnel 这一段；客户端本地线路仍可能有差异。"
  echo

  for combo in "${combos[@]}"; do
    read -r protocol edge <<< "$combo"
    case "$edge" in
      4) ip_label="IPv4" ;;
      6) ip_label="IPv6" ;;
      *) ip_label="auto" ;;
    esac

    yellow "测试 ${protocol} + ${ip_label} ..."
    if ! restart_argo_with_tuning "$protocol" "$edge" 10; then
      yellow "  跳过：未获取到 trycloudflare.com 域名。"
      continue
    fi

    if ! wait_argo_https_reachable 6; then
      yellow "  跳过：HTTPS 暂未可达。"
      continue
    fi

    ms="$(measure_argo_latency_ms 2 || true)"
    if [[ -z "$ms" ]]; then
      yellow "  跳过：测速失败。"
      continue
    fi

    echo "  测得延迟：${ms} ms"
    if [[ -z "$best_ms" || "$ms" -lt "$best_ms" ]]; then
      best_ms="$ms"
      best_protocol="$protocol"
      best_edge="$edge"
    fi
  done

  echo
  if [[ -z "$best_ms" ]]; then
    red "自动优选失败：所有组合都未测出有效结果，恢复原参数。"
    restart_argo_with_tuning "$old_protocol" "$old_edge" 10 || true
    build_argo_share_files "0" || true
    save_state
    if [[ "$refresh_sub" == "1" ]]; then
      refresh_subscription_service
    fi
    return 1
  fi

  case "$best_edge" in
    4) ip_label="IPv4" ;;
    6) ip_label="IPv6" ;;
    *) ip_label="auto" ;;
  esac

  yellow "最佳组合：${best_protocol} + ${ip_label}，本轮最低 ${best_ms} ms。"
  if ! restart_argo_with_tuning "$best_protocol" "$best_edge"; then
    if argo_is_named_tunnel; then
      yellow "最佳组合已写入，但 cloudflared 重启可能尚未稳定；稍后可再次刷新节点信息。"
    else
      yellow "最佳组合已写入，但暂未抓到新域名；稍后可再次刷新节点信息。"
    fi
  fi

  build_argo_share_files "0" || true
  save_state
  if [[ "$refresh_sub" == "1" ]]; then
    refresh_subscription_service
  fi

  green "Argo 自动优选完成"
  return 0
}

auto_tune_argo() {
  require_root

  if ! load_state || ! has_argo_install; then
    red "未检测到 Argo 安装记录"
    return
  fi

  auto_tune_argo_core "1" || true
  echo
  show_argo_node_info
}

refresh_argo_node() {
  require_root

  if ! load_state || ! has_argo_install; then
    red "未检测到 Argo 安装记录"
    return
  fi

  if argo_is_named_tunnel; then
    yellow "正在重启 Cloudflare Named Tunnel 并刷新 Argo 分享 / 订阅。"
  else
    yellow "正在重启 Quick Tunnel 并刷新 Argo 临时域名。"
  fi
  if ! restart_argo_with_tuning "${ARGO_PROTOCOL:-http2}" "${ARGO_EDGE_IP_VERSION:-auto}"; then
    if argo_is_named_tunnel; then
      yellow "cloudflared 已重启，但固定隧道可能尚未稳定；稍后可再次刷新。"
    else
      yellow "cloudflared 已重启，但暂未抓到 trycloudflare.com 域名；稍后可再次刷新。"
    fi
  fi
  build_argo_share_files "0" || true
  save_state
  refresh_subscription_service
  show_argo_node_info
}

argo_subscription_needs_refresh() {
  local marker

  if [[ -z "${ARGO_DOMAIN:-}" ]]; then
    return 1
  fi

  # Generated payloads carry the client SNI / Host, which is the tunnel host
  # except when a Named Tunnel pins a custom ARGO_EDGE_SNI.
  marker="$(argo_client_sni 2>/dev/null || printf '%s' "$ARGO_DOMAIN")"
  [[ -n "$marker" ]] || marker="$ARGO_DOMAIN"

  if [[ ! -s "$ARGO_SUB_RAW_TXT" ]] || ! grep -Fq "$marker" "$ARGO_SUB_RAW_TXT"; then
    return 0
  fi

  if [[ ! -s "$COMBO_SUB_RAW_TXT" ]] || ! grep -Fq "$marker" "$COMBO_SUB_RAW_TXT"; then
    return 0
  fi

  if has_subscription_service; then
    if [[ ! -s "$SUB_URI_RAW_TXT" ]] || ! grep -Fq "$marker" "$SUB_URI_RAW_TXT"; then
      return 0
    fi
    if [[ ! -s "$SUB_CLASH_YAML" ]] || ! grep -Fq "$marker" "$SUB_CLASH_YAML"; then
      return 0
    fi
  fi

  return 1
}

clear_stale_argo_share_files() {
  ARGO_DOMAIN=""
  rm -f "$ARGO_SHARE_TXT" "$ARGO_SUB_RAW_TXT" "$ARGO_SUB_B64_TXT" "$ARGO_QR_PNG"
}

refresh_argo_subscription_once() {
  local domain_attempts="45" mode="${1:-manual}" old_domain="" saved_argo_enabled=""

  require_root

  if ! load_state || ! has_argo_install; then
    if [[ "$mode" == "manual" ]]; then
      yellow "未检测到 Argo 安装记录，已跳过刷新。"
    fi
    return 0
  fi

  normalize_argo_tuning
  old_domain="${ARGO_DOMAIN:-}"

  if [[ "$mode" == "manual" ]]; then
    install_self_script || true
    if [[ ! -f "${UNIT_DIR}/${ARGO_SERVICE}" ]]; then
      write_argo_service
      svc_daemon_reload
    fi
    svc_enable "$ARGO_SERVICE" >/dev/null 2>&1 || true
    enable_argo_refresh_automation
    if ! svc_is_active "$ARGO_SERVICE"; then
      svc_restart "$ARGO_SERVICE" >/dev/null 2>&1 || true
    fi
  fi

  if [[ "$mode" == "request" ]]; then
    domain_attempts="3"
  elif [[ "$mode" == "systemd" || "$mode" == "subscription-prestart" ]]; then
    domain_attempts="60"
  fi

  if ! refresh_argo_domain "$domain_attempts"; then
    if [[ "$mode" == "manual" ]]; then
      yellow "暂未获取到新的 trycloudflare.com 域名，稍后 cloudflared 启动稳定后会再刷新。"
    else
      ARGO_SKIP_SERVICE_ENSURE="1"
      clear_stale_argo_share_files
      save_state
      saved_argo_enabled="${ARGO_ENABLED:-0}"
      ARGO_ENABLED="0"
      build_subscription_payload_files || true
      if has_subscription_service; then
        prepare_subscription_permissions || true
      fi
      build_combined_subscription_files || true
      if [[ "$mode" != "subscription-prestart" && "$mode" != "request" ]]; then
        svc_restart "$SUB_SERVICE" >/dev/null 2>&1 || true
      fi
      ARGO_ENABLED="$saved_argo_enabled"
      ARGO_SKIP_SERVICE_ENSURE="0"
    fi
    return 0
  fi

  if [[ "$mode" != "manual" && "$old_domain" == "$ARGO_DOMAIN" ]] && ! argo_subscription_needs_refresh; then
    return 0
  fi

  ARGO_SKIP_SERVICE_ENSURE="1"
  build_argo_share_files "0" || true
  save_state

  if [[ "$mode" == "subscription-prestart" || "$mode" == "request" ]]; then
    if build_subscription_payload_files; then
      if has_subscription_service; then
        prepare_subscription_permissions || true
      fi
    fi
  else
    refresh_subscription_service || true
  fi
  build_combined_subscription_files || true
  ARGO_SKIP_SERVICE_ENSURE="0"

  if [[ "$mode" == "manual" ]]; then
    if [[ -n "$old_domain" && "$old_domain" != "$ARGO_DOMAIN" ]]; then
      yellow "Argo 临时域名已更新：${old_domain} -> ${ARGO_DOMAIN}"
    fi
    green "Argo 域名和订阅已刷新。"
  fi
}

argo_manual_tuning_menu() {
  local choice

  if ! load_state || ! has_argo_install; then
    red "未检测到 Argo 安装记录"
    return
  fi

  normalize_argo_tuning

  echo "当前 Argo 参数：protocol=${ARGO_PROTOCOL}, edge-ip-version=${ARGO_EDGE_IP_VERSION}"
  echo
  echo "高级手动切换："
  echo "1) quic  + auto"
  echo "2) quic  + IPv4"
  echo "3) quic  + IPv6"
  echo "4) http2 + auto"
  echo "5) http2 + IPv4"
  echo "6) http2 + IPv6"
  echo "7) 仅刷新 Argo 分享 / 订阅"
  echo "0) 返回"
  read -r -p "请选择 [0-7]: " choice || return 0

  case "$choice" in
    1) run_locked_menu_action apply_argo_tuning "quic" "auto" ;;
    2) run_locked_menu_action apply_argo_tuning "quic" "4" ;;
    3) run_locked_menu_action apply_argo_tuning "quic" "6" ;;
    4) run_locked_menu_action apply_argo_tuning "http2" "auto" ;;
    5) run_locked_menu_action apply_argo_tuning "http2" "4" ;;
    6) run_locked_menu_action apply_argo_tuning "http2" "6" ;;
    7) run_locked_menu_action refresh_argo_node ;;
    *) ;;
  esac
}

persist_argo_edge_server_file() {
  local tmp_file

  apply_state_dir_permissions
  tmp_file="$(mktemp "${ARGO_EDGE_SERVER_FILE}.tmp.XXXXXX")"
  printf '%s\n' "$ARGO_EDGE_SERVER" > "$tmp_file"
  chmod 0600 "$tmp_file"
  mv -f "$tmp_file" "$ARGO_EDGE_SERVER_FILE"
}

# Resolve an Argo edge candidate to the IPv4/IPv6 addresses a client could dial.
argo_edge_candidate_ips() {
  local candidate="${1:-}" resolved=""
  candidate="${candidate#[}"
  candidate="${candidate%]}"

  [[ -n "$candidate" ]] || return 1

  if [[ "$candidate" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || [[ "$candidate" == *:* ]]; then
    printf '%s\n' "$candidate"
    return 0
  fi

  if command -v getent >/dev/null 2>&1; then
    resolved="$(getent ahostsv4 "$candidate" 2>/dev/null | awk '{ print $1 }' | sort -u || true)"
    if [[ -z "$resolved" ]]; then
      resolved="$(getent ahostsv6 "$candidate" 2>/dev/null | awk '{ print $1 }' | sort -u || true)"
    fi
    if [[ -n "$resolved" ]]; then
      printf '%s\n' "$resolved"
      return 0
    fi
  fi

  python3 - "$candidate" <<'PY' 2>/dev/null || true
import socket
import sys

for family in (socket.AF_INET, socket.AF_INET6):
    try:
        infos = socket.getaddrinfo(sys.argv[1], 443, family, socket.SOCK_STREAM)
    except OSError:
        continue
    addrs = sorted({info[4][0] for info in infos})
    if addrs:
        for address in addrs:
            print(address)
        break
PY
}

# Decide whether an HTTP status proves the Cloudflare edge actually reached
# the tunnel origin.
argo_edge_status_is_reachable() {
  case "${1:-}" in
    000|403|5??) return 1 ;;
    [234]??) return 0 ;;
    *) return 1 ;;
  esac
}

# Probe one already-resolved edge address and print "<milliseconds> <code>".
argo_edge_probe_address() {
  local sni="${1:-}" ip="${2:-}" resolve_ip="" result="" code="" total="" ms=""

  [[ -n "$sni" && -n "$ip" ]] || return 1
  resolve_ip="$(format_uri_host "$ip")"

  if ! result="$(curl --proto '=https' --proto-redir '=https' --tlsv1.2 -o /dev/null -sS --connect-timeout 3 --max-time 6 \
    --resolve "${sni}:443:${resolve_ip}" \
    -w '%{http_code} %{time_total}' "https://${sni}/" 2>/dev/null)"; then
    return 1
  fi

  read -r code total <<< "$result" || return 1
  [[ "$code" =~ ^[0-9]{3}$ ]] || return 1
  [[ "$total" =~ ^[0-9]+([.][0-9]+)?$ ]] || return 1
  argo_edge_status_is_reachable "$code" || return 1

  ms="$(awk -v t="$total" 'BEGIN { printf "%d", (t * 1000) + 0.5 }')"
  printf '%s %s' "$ms" "$code"
}

# Measure the VPS -> Cloudflare edge leg for one candidate hostname and print
# "<milliseconds> <ip> <code>" for its fastest reachable address.
argo_edge_measure_candidate() {
  local candidate="${1:-}" sni="${2:-}" ip="" probe="" ms="" code=""
  local best_ms="" best_ip="" best_code=""

  [[ -n "$candidate" && -n "$sni" ]] || return 1

  while IFS= read -r ip; do
    [[ -n "$ip" ]] || continue
    probe="$(argo_edge_probe_address "$sni" "$ip")" || continue
    read -r ms code <<< "$probe" || continue
    if [[ -z "$best_ms" || "$ms" -lt "$best_ms" ]]; then
      best_ms="$ms"
      best_ip="$ip"
      best_code="$code"
    fi
  done < <(argo_edge_candidate_ips "$candidate")

  [[ -n "$best_ms" ]] || return 1
  printf '%s %s %s' "$best_ms" "$best_ip" "$best_code"
}

auto_pick_argo_edge_server() {
  local -a candidates=()
  local candidate sni measured ms ip code best="" best_ms="" best_ip=""

  if [[ -n "${ARGO_EDGE_CANDIDATES:-}" ]]; then
    IFS=' ' read -r -a candidates <<< "${ARGO_EDGE_CANDIDATES}"
  fi
  [[ "${#candidates[@]}" -gt 0 ]] || candidates=("$ARGO_EDGE_SERVER_DEFAULT")

  require_root
  if ! load_state || ! has_argo_install; then
    red "未检测到 Argo 安装记录"
    return 1
  fi

  normalize_argo_edge_server
  sni="$(argo_client_sni)" || {
    red "无法确定 Argo SNI / Host，请先刷新节点信息。"
    return 1
  }

  yellow "开始优选 Argo 客户端连接地址（SNI / Host 保持 ${sni} 不变）。"
  yellow "只保留真正转发到隧道的边缘（403 被 Cloudflare 拦截、5xx/超时均淘汰）。"
  for candidate in "${candidates[@]}"; do
    [[ -n "$candidate" ]] || continue
    if ! argo_is_valid_edge_server "$candidate"; then
      echo "  ${candidate}: 格式无效，跳过"
      continue
    fi
    if measured="$(argo_edge_measure_candidate "$candidate" "$sni")"; then
      read -r ms ip code <<< "$measured" || continue
      echo "  ${candidate} (${ip}): ${ms} ms [${code}]"
      if [[ -z "$best_ms" || "$ms" -lt "$best_ms" ]]; then
        best_ms="$ms"
        best="$candidate"
        best_ip="$ip"
      fi
    else
      echo "  ${candidate}: 不可用（无法解析 / 被拦截 / 未转发到隧道）"
    fi
  done

  if [[ -z "$best" ]]; then
    red "所有候选地址均不可用，保留当前地址 ${ARGO_EDGE_SERVER}。"
    return 1
  fi

  ARGO_EDGE_SERVER="$best"
  persist_argo_edge_server_file
  save_state
  build_argo_share_files "0" || true
  refresh_subscription_service || true
  green "已选择延迟最低的可用连接地址：${best}（${best_ip}，${best_ms} ms）"
}

prompt_argo_edge_server() {
  local answer=""

  require_root
  if ! load_state || ! has_argo_install; then
    red "未检测到 Argo 安装记录"
    return 1
  fi

  normalize_argo_edge_server
  normalize_argo_edge_sni
  echo "当前 Argo 客户端连接地址: ${ARGO_EDGE_SERVER}"
  echo "当前 SNI / Host 模式      : ${ARGO_EDGE_SNI_MODE}${ARGO_EDGE_SNI:+ (${ARGO_EDGE_SNI})}"
  echo
  read -r -p "请输入新的连接地址（域名、IPv4 或 IPv6，回车取消）: " answer
  [[ -n "$answer" ]] || return 0
  answer="$(printf '%s' "$answer" | tr '[:upper:]' '[:lower:]')"
  answer="${answer#[}"
  answer="${answer%]}"
  if ! argo_is_valid_edge_server "$answer"; then
    red "地址格式无效: ${answer}"
    return 1
  fi

  ARGO_EDGE_SERVER="$answer"
  persist_argo_edge_server_file
  save_state
  build_argo_share_files "0" || true
  refresh_subscription_service || true
  green "Argo 客户端连接地址已更新为 ${ARGO_EDGE_SERVER}"
}

prompt_argo_edge_sni() {
  local choice="" answer=""

  require_root
  if ! load_state || ! has_argo_install; then
    red "未检测到 Argo 安装记录"
    return 1
  fi

  normalize_argo_edge_sni
  echo "1) 跟随隧道（Quick Tunnel 用当前 trycloudflare.com；Named 用固定域名）"
  echo "2) 固定自定义 SNI / Host（仅 Named Tunnel 生效）"
  echo "0) 返回"
  read -r -p "请选择 [0-2]: " choice || return 0
  case "$choice" in
    1)
      ARGO_EDGE_SNI_MODE="tunnel"
      ARGO_EDGE_SNI=""
      ;;
    2)
      if ! argo_is_named_tunnel; then
        yellow "Quick Tunnel 必须使用 trycloudflare.com 作为 SNI / Host，无法固定自定义值。"
        return 0
      fi
      read -r -p "请输入固定 SNI / Host 域名: " answer
      answer="$(normalize_argo_host "$answer")"
      if ! chain_is_valid_sni "$answer"; then
        red "SNI 格式无效: ${answer:-<empty>}"
        return 1
      fi
      ARGO_EDGE_SNI_MODE="fixed"
      ARGO_EDGE_SNI="$answer"
      ;;
    *) return 0 ;;
  esac

  save_state
  build_argo_share_files "0" || true
  refresh_subscription_service || true
  green "Argo SNI / Host 模式已更新: ${ARGO_EDGE_SNI_MODE}${ARGO_EDGE_SNI:+ (${ARGO_EDGE_SNI})}"
}

argo_edge_server_menu() {
  local choice=""

  while true; do
    if ! load_state || ! has_argo_install; then
      red "未检测到 Argo 安装记录"
      return
    fi
    normalize_argo_edge_server
    normalize_argo_edge_sni
    clear 2>/dev/null || true
    cat <<EOF
=============================================
      Argo 优选地址 / SNI / 隧道设置
=============================================
当前连接地址 : ${ARGO_EDGE_SERVER}
SNI / Host   : ${ARGO_EDGE_SNI_MODE}${ARGO_EDGE_SNI:+ (${ARGO_EDGE_SNI})}
隧道模式     : ${ARGO_TUNNEL_MODE:-quick}${ARGO_FIXED_DOMAIN:+ (${ARGO_FIXED_DOMAIN})}
本地后端端口 : 127.0.0.1:${ARGO_LOCAL_PORT}
1) 手动设置连接地址（域名 / IPv4 / IPv6）
2) 自动优选连接地址（测延迟取最低）
3) 设置 SNI / Host 模式
4) 高级参数（protocol / edge-ip-version / 刷新订阅）
5) 切换 Argo 隧道模式（Quick / Fixed Named Tunnel）
0) 返回
=============================================
EOF
    read -r -p "请选择 [0-5]: " choice || break
    case "$choice" in
      1) run_locked_menu_action prompt_argo_edge_server; pause ;;
      2) run_locked_menu_action auto_pick_argo_edge_server; pause ;;
      3) run_locked_menu_action prompt_argo_edge_sni; pause ;;
      4) argo_tuning_menu; pause ;;
      5) run_locked_menu_action switch_argo_tunnel_mode; pause ;;
      0) return ;;
      *) ;;
    esac
  done
}

argo_tuning_menu() {
  local choice

  if ! load_state || ! has_argo_install; then
    red "未检测到 Argo 安装记录"
    return
  fi

  normalize_argo_tuning

  echo "当前 Argo 参数：protocol=${ARGO_PROTOCOL}, edge-ip-version=${ARGO_EDGE_IP_VERSION}"
  echo
  echo "1) 自动优选并应用（推荐）"
  echo "2) 仅刷新 Argo 分享 / 订阅"
  echo "3) 高级手动切换"
  echo "0) 返回"
  read -r -p "请选择 [0-3]: " choice || return 0

  case "$choice" in
    1) run_locked_menu_action auto_tune_argo ;;
    2) run_locked_menu_action refresh_argo_node ;;
    3) argo_manual_tuning_menu ;;
    *) ;;
  esac
}

build_combined_subscription_files() {
  if has_argo_install && [[ "${SUB_ARGO_PRE_RESOLVED:-0}" != "1" ]]; then
    ensure_argo_quick_service
    resolve_argo_domain "0" || true
  fi

  if ! SUB_ARGO_PRE_RESOLVED=1 write_uri_subscription_raw "$COMBO_SUB_RAW_TXT"; then
    rm -f "$COMBO_SUB_RAW_TXT" "$COMBO_SUB_B64_TXT" "$COMBO_QR_PNG"
    return 1
  fi

  base64 -w 0 < "$COMBO_SUB_RAW_TXT" > "$COMBO_SUB_B64_TXT"
  chmod 0600 "$COMBO_SUB_RAW_TXT" "$COMBO_SUB_B64_TXT"
  if has_subscription_service; then
    if SUB_ARGO_PRE_RESOLVED=1 build_subscription_payload_files; then
      prepare_subscription_permissions
    fi
    if command -v qrencode >/dev/null 2>&1; then
      printf '%s' "$(subscription_url)" | qrencode -o "$COMBO_QR_PNG" -t PNG -s 8 -m 2 >/dev/null 2>&1 || true
      [[ -f "$COMBO_QR_PNG" ]] && chmod 0600 "$COMBO_QR_PNG" || true
    fi
  else
    rm -f "$COMBO_QR_PNG"
  fi
}

install_hysteria2_core() {
  if ! cert_matches_domain || ! cert_is_currently_valid; then
    red "当前域名证书不可用，请先执行菜单 4 修复证书。"
    return 1
  fi

  if [[ -n "${HY2_PORT:-}" || -n "${HY2_PORT_RANGE:-}" ]]; then
    clear_hy2_port_hopping_rules
  fi

  install_hysteria2_binary
  resolve_hy2_server_addr
  pick_hy2_port_range
  generate_hy2_password
  HY2_ENABLED="1"
  apply_hy2_port_hopping_rules
  write_hysteria2_config
  build_hysteria2_share_files
  return 0
}

show_hysteria2_node_info() {
  if ! load_state || [[ "${HY2_ENABLED:-0}" != "1" ]]; then
    red "未检测到 Hysteria2 安装记录"
    return
  fi

  if [[ ! -f "$HY2_SHARE_TXT" || ! -f "$HY2_CLIENT_YAML" ]]; then
    build_hysteria2_share_files
  fi

  cyan "============== Hysteria2 节点信息 =============="
  echo "[Hysteria2 URL]"
  sed -n '/^=== Hysteria2 URI ===$/ {n;p;}' "$HY2_SHARE_TXT"
  cyan "==============================================="
}

reset_hysteria2_password() {
  require_root

  if ! load_state || [[ "${HY2_ENABLED:-0}" != "1" ]]; then
    red "未检测到 Hysteria2 安装记录"
    return
  fi

  yellow "此操作将重置 Hysteria2 密码。"
  if [[ "${HY2_OBFS_ENABLED:-0}" == "1" ]]; then
    yellow "当前已启用 obfs(salamander)，本次也会同步重置 obfs 密码。"
  fi
  backup_existing_files
  arm_auto_rollback
  generate_hy2_password
  write_hysteria2_config
  save_state
  build_hysteria2_share_files
  refresh_subscription_service
  disarm_auto_rollback

  green "Hysteria2 密码已重置"
  echo
  show_hysteria2_node_info
}

reset_anytls_password() {
  require_root

  if ! load_state || [[ "${ANYTLS_ENABLED:-0}" != "1" ]]; then
    red "未检测到 AnyTLS 安装记录"
    return
  fi

  yellow "此操作将重置 AnyTLS 密码，并重新生成 Clash / mihomo YAML。"
  backup_existing_files
  arm_auto_rollback
  install_sing_box
  generate_anytls_password
  write_anytls_config
  save_state
  build_anytls_share_files
  refresh_subscription_service
  disarm_auto_rollback

  green "AnyTLS 密码已重置"
  echo
  show_anytls_node_info
}

reset_ss2022_password() {
  require_root

  if ! load_state || [[ "${SS2022_ENABLED:-0}" != "1" ]]; then
    red "未检测到 Shadowsocks-2022 安装记录"
    return
  fi

  yellow "此操作将重置 Shadowsocks-2022 密码（保留现有加密算法 ${SS2022_CIPHER}），并重新生成 Clash / mihomo YAML。"
  backup_existing_files
  arm_auto_rollback
  install_sing_box
  generate_ss2022_password 1
  write_ss2022_config
  save_state
  build_ss2022_share_files
  refresh_subscription_service
  disarm_auto_rollback

  green "Shadowsocks-2022 密码已重置"
  echo
  show_ss2022_node_info
}

reset_argo_credentials() {
  require_root

  if ! load_state || ! has_argo_install; then
    red "未检测到 Argo 安装记录"
    return
  fi

  yellow "此操作将重置 Argo VLESS UUID 与 WebSocket 路径。"
  backup_existing_files
  arm_auto_rollback
  ARGO_UUID="$(cat /proc/sys/kernel/random/uuid)"
  ARGO_WS_PATH="/argo-$(openssl rand -hex 8)"
  write_sing_box_config
  save_state
  build_argo_share_files "0" || true
  refresh_subscription_service
  disarm_auto_rollback

  green "Argo 凭证已重置"
  echo
  show_argo_node_info
}

reset_subscription_path() {
  require_root

  if ! load_state || ! has_subscription_service; then
    red "未检测到已启用的智能订阅服务"
    return
  fi

  yellow "此操作将轮换智能订阅 URL 密钥路径，旧订阅链接将立即失效。"
  backup_existing_files
  arm_auto_rollback
  generate_subscription_path
  save_state
  refresh_subscription_service
  disarm_auto_rollback

  green "智能订阅路径已轮换"
  print_subscription_links "$(subscription_url)"
}

reset_all_credentials() {
  require_root

  if ! load_state; then
    red "未检测到安装记录"
    return
  fi

  yellow "此操作将以单次原子更新重置所有已启用协议凭证及订阅路径。"
  backup_existing_files
  arm_auto_rollback

  if has_vless_install; then
    generate_keys_and_ids
  fi
  if has_hy2_install; then
    generate_hy2_password
  fi
  if has_anytls_install; then
    generate_anytls_password
  fi
  if has_ss2022_install; then
    generate_ss2022_password 1
  fi
  if has_argo_install; then
    ARGO_UUID="$(cat /proc/sys/kernel/random/uuid)"
    ARGO_WS_PATH="/argo-$(openssl rand -hex 8)"
  fi
  if has_subscription_service; then
    generate_subscription_path
  fi

  if has_sing_box_protocol_install; then
    write_sing_box_config
  fi
  save_state

  if has_vless_install; then
    build_client_files
  fi
  if has_hy2_install; then
    build_hysteria2_share_files
  fi
  if has_anytls_install; then
    build_anytls_share_files
  fi
  if has_ss2022_install; then
    build_ss2022_share_files
  fi
  if has_argo_install; then
    build_argo_share_files "0" || true
  fi

  refresh_subscription_service
  disarm_auto_rollback

  green "全部已安装协议凭证与订阅路径已重置"
  echo
  show_node_info
}

uninstall_hysteria2() {
  require_root

  if ! load_state || [[ "${HY2_ENABLED:-0}" != "1" ]]; then
    red "未检测到 Hysteria2 安装记录"
    return
  fi

  yellow "将从 sing-box 中移除 Hysteria2 入站，并清理分享文件"
  yellow "不会自动卸载 sing-box 二进制"
  read -r -p "确认卸载 Hysteria2？[y/N]: " ans
  [[ "$ans" =~ ^[Yy]$ ]] || return

  backup_existing_files
  arm_auto_rollback
  svc_disable_now "$HY2_SERVICE" >/dev/null 2>&1 || true
  clear_hy2_port_hopping_rules
  rm -f "${UNIT_DIR}/${HY2_SERVICE}" "$HYSTERIA_CFG" "$HY2_CERT_FILE" "$HY2_KEY_FILE"
  rmdir /etc/hysteria >/dev/null 2>&1 || true
  rm -f "$HY2_CLIENT_YAML" "$HY2_CLIENT_OFFICIAL_YAML" "$HY2_CLIENT_SINGBOX_JSON" "$HY2_SHARE_TXT" "$HY2_SUB_RAW_TXT" "$HY2_SUB_NOHOP_RAW_TXT" "$HY2_SUB_B64_TXT" "$HY2_QR_PNG"
  svc_daemon_reload >/dev/null 2>&1 || true
  HY2_ENABLED="0"
  HY2_PORT=""
  HY2_PORT_RANGE=""
  HY2_PASSWORD=""
  HY2_OBFS_ENABLED="0"
  HY2_OBFS_PASSWORD=""
  HY2_SERVER_ADDR=""
  HY2_TLS_SNI=""
  write_sing_box_config
  save_state
  refresh_subscription_service
  disarm_auto_rollback

  green "Hysteria2 已卸载（配置级）"
}

uninstall_anytls() {
  require_root

  if ! load_state || [[ "${ANYTLS_ENABLED:-0}" != "1" ]]; then
    red "未检测到 AnyTLS 安装记录"
    return
  fi

  yellow "将从 sing-box 中移除 AnyTLS 入站，并清理分享文件"
  yellow "不会自动卸载 sing-box 二进制: ${SING_BOX_BIN}"
  read -r -p "确认卸载 AnyTLS？[y/N]: " ans
  [[ "$ans" =~ ^[Yy]$ ]] || return

  backup_existing_files
  arm_auto_rollback
  svc_disable_now "$MIHOMO_ANYTLS_SERVICE" >/dev/null 2>&1 || true
  rm -rf "$MIHOMO_ANYTLS_DIR"
  rm -f "${UNIT_DIR}/${MIHOMO_ANYTLS_SERVICE}" "$ANYTLS_CLIENT_YAML" "$ANYTLS_SHARE_TXT" "$ANYTLS_SUB_RAW_TXT" "$ANYTLS_SUB_B64_TXT" "$ANYTLS_QR_PNG"
  svc_daemon_reload >/dev/null 2>&1 || true

  ANYTLS_ENABLED="0"
  ANYTLS_PORT=""
  ANYTLS_PASSWORD=""
  ANYTLS_SERVER_ADDR=""
  ANYTLS_TLS_SNI=""
  write_sing_box_config
  save_state
  refresh_subscription_service
  disarm_auto_rollback

  green "AnyTLS 已卸载（配置级）"
}

uninstall_ss2022() {
  require_root

  if ! load_state || [[ "${SS2022_ENABLED:-0}" != "1" ]]; then
    red "未检测到 Shadowsocks-2022 安装记录"
    return
  fi

  yellow "将从 sing-box 中移除 Shadowsocks-2022 入站，并清理分享文件"
  yellow "不会自动卸载 sing-box 二进制: ${SING_BOX_BIN}"
  read -r -p "确认卸载 Shadowsocks-2022？[y/N]: " ans
  [[ "$ans" =~ ^[Yy]$ ]] || return

  backup_existing_files
  arm_auto_rollback
  svc_disable_now "$MIHOMO_SS2022_SERVICE" >/dev/null 2>&1 || true
  rm -rf "$MIHOMO_SS2022_DIR"
  rm -f "${UNIT_DIR}/${MIHOMO_SS2022_SERVICE}" "$SS2022_CLIENT_YAML" "$SS2022_SHARE_TXT" "$SS2022_SUB_RAW_TXT" "$SS2022_SUB_B64_TXT" "$SS2022_QR_PNG"
  svc_daemon_reload >/dev/null 2>&1 || true

  SS2022_ENABLED="0"
  SS2022_PORT=""
  SS2022_PASSWORD=""
  SS2022_ORIGIN_USER="origin"
  SS2022_ORIGIN_PASSWORD=""
  SS2022_SERVER_ADDR=""
  write_sing_box_config
  save_state
  refresh_subscription_service
  disarm_auto_rollback

  green "Shadowsocks-2022 已卸载（配置级）"
}

uninstall_argo() {
  require_root

  if ! load_state || [[ "${ARGO_ENABLED:-0}" != "1" ]]; then
    red "未检测到 Argo 安装记录"
    return
  fi

  yellow "将停止并清理 Argo / Cloudflare Tunnel 配置与分享文件"
  yellow "不会自动卸载 cloudflared 二进制: ${CLOUDFLARED_BIN}"
  read -r -p "确认卸载 Argo？[y/N]: " ans
  [[ "$ans" =~ ^[Yy]$ ]] || return

  backup_existing_files
  arm_auto_rollback
  svc_disable_now "$ARGO_REFRESH_PATH" "$ARGO_REFRESH_TIMER" "$ARGO_REFRESH_SERVICE" "$ARGO_SERVICE" >/dev/null 2>&1 || true
  rm -f "${UNIT_DIR}/${ARGO_SERVICE}" "${UNIT_DIR}/${ARGO_REFRESH_SERVICE}" "${UNIT_DIR}/${ARGO_REFRESH_TIMER}" "${UNIT_DIR}/${ARGO_REFRESH_PATH}" \
    "$ARGO_SHARE_TXT" "$ARGO_SUB_RAW_TXT" "$ARGO_SUB_B64_TXT" "$ARGO_QR_PNG" "$ARGO_BOOT_LOG" "$ARGO_TOKEN_FILE" "$ARGO_EDGE_SERVER_FILE"
  rm -rf "$ARGO_STATE_DIR"
  svc_daemon_reload >/dev/null 2>&1 || true

  local del_argo_user="${ARGO_SERVICE_USER_CREATED:-0}"
  local del_argo_group="${ARGO_SERVICE_GROUP_CREATED:-0}"

  ARGO_ENABLED="0"
  ARGO_LOCAL_PORT=""
  ARGO_UUID=""
  ARGO_WS_PATH=""
  ARGO_DOMAIN=""
  ARGO_TUNNEL_MODE="quick"
  ARGO_FIXED_DOMAIN=""
  ARGO_TUNNEL_TOKEN=""
  ARGO_PROTOCOL="http2"
  ARGO_EDGE_IP_VERSION="auto"
  ARGO_EDGE_SNI_MODE="tunnel"
  ARGO_EDGE_SNI=""
  ARGO_SERVICE_USER_CREATED="0"
  ARGO_SERVICE_GROUP_CREATED="0"
  write_sing_box_config
  save_state
  refresh_subscription_service
  disarm_auto_rollback
  if [[ "$del_argo_user" == "1" ]]; then
    acct_delete_user "$ARGO_SERVICE_USER"
  fi
  if [[ "$del_argo_group" == "1" ]]; then
    acct_delete_group "$ARGO_SERVICE_GROUP"
  fi

  green "Argo 已卸载（配置级）"
}

reset_menu() {
  local choice

  if ! load_state; then
    red "未检测到安装记录"
    return
  fi

  echo "请选择要重置的协议参数："
  if has_vless_install; then
    echo "1) 重置 VLESS 参数"
  fi
  if has_hy2_install; then
    echo "2) 重置 Hysteria2 密码"
  fi
  if has_anytls_install; then
    echo "3) 重置 AnyTLS 密码"
  fi
  if has_ss2022_install; then
    echo "4) 重置 Shadowsocks-2022 密码"
  fi
  if has_argo_install; then
    echo "5) 重置 Argo 凭证（UUID / WS 路径）"
  fi
  if has_subscription_service; then
    echo "6) 轮换智能订阅链接路径"
  fi
  if has_vless_install || has_hy2_install || has_anytls_install || has_ss2022_install || has_argo_install || has_subscription_service; then
    echo "7) 重置全部已安装协议及订阅路径（单次原子更新）"
  fi
  echo "0) 返回"
  read -r -p "请选择: " choice || return 0

  case "$choice" in
    1)
      if has_vless_install; then
        reset_node_identity
      fi
      ;;
    2)
      if has_hy2_install; then
        reset_hysteria2_password
      fi
      ;;
    3)
      if has_anytls_install; then
        reset_anytls_password
      fi
      ;;
    4)
      if has_ss2022_install; then
        reset_ss2022_password
      fi
      ;;
    5)
      if has_argo_install; then
        reset_argo_credentials
      fi
      ;;
    6)
      if has_subscription_service; then
        reset_subscription_path
      fi
      ;;
    7)
      reset_all_credentials
      ;;
    *)
      ;;
  esac
}

L2TP_META_ALLOWED_KEYS="L2TP_PPTP_PSK L2TP_PPTP_IFACE L2TP_PPTP_FORWARD_BEFORE"
SOCKS5_META_ALLOWED_KEYS="SOCKS5_PORT SOCKS5_SERVICE_USER_CREATED SOCKS5_SERVICE_GROUP_CREATED"

l2tp_load_meta() {
  [[ -f "$L2TP_PPTP_META" && ! -L "$L2TP_PPTP_META" ]] || return 1
  L2TP_PPTP_PSK=""
  L2TP_PPTP_IFACE=""
  L2TP_PPTP_FORWARD_BEFORE=""
  safe_load_kv_file "$L2TP_PPTP_META" "$L2TP_META_ALLOWED_KEYS"
}

socks5_load_meta() {
  [[ -f "$SOCKS5_META" && ! -L "$SOCKS5_META" ]] || return 1
  SOCKS5_PORT=""
  SOCKS5_SERVICE_USER_CREATED="0"
  SOCKS5_SERVICE_GROUP_CREATED="0"
  safe_load_kv_file "$SOCKS5_META" "$SOCKS5_META_ALLOWED_KEYS"
}

has_l2tp_pptp_install() {
  [[ -f "$L2TP_PPTP_MARKER" && -f "$L2TP_PPTP_META" ]]
}

has_socks5_install() {
  [[ -f "$SOCKS5_MARKER" && -f "$SOCKS5_META" && -f "$SOCKS5_CONFIG" ]]
}

has_legacy_socks5_install() {
  [[ -f "$SOCKS5_MARKER" && -f "$SOCKS5_META" && ! -f "$SOCKS5_CONFIG" && -f "$SOCKS5_LEGACY_CONFIG" ]]
}

has_any_socks5_install() {
  has_socks5_install || has_legacy_socks5_install
}

vpn_is_virtual_interface() {
  case "${1:-}" in
    ""|lo|ppp*|tun*|tap*|wg*|docker*|veth*|br-*) return 0 ;;
    *) return 1 ;;
  esac
}

vpn_default_interface() {
  local iface=""
  iface="$(ip route get 1.1.1.1 2>/dev/null | awk '
    { for (i = 1; i <= NF; i++) if ($i == "dev" && (i + 1) <= NF) { print $(i + 1); exit } }
  ' || true)"
  if [[ -n "$iface" ]] && ! vpn_is_virtual_interface "$iface"; then
    printf '%s\n' "$iface"
    return 0
  fi
  while IFS= read -r iface; do
    if [[ -n "$iface" ]] && ! vpn_is_virtual_interface "$iface"; then
      printf '%s\n' "$iface"
      return 0
    fi
  done < <(ip -o -4 route show default 2>/dev/null | awk '
    { for (i = 1; i <= NF; i++) if ($i == "dev" && (i + 1) <= NF) { print $(i + 1); break } }
  ' || true)
  return 1
}

ensure_ubuntu_universe_for_packages() {
  local package
  local -a packages=("$@") missing=()

  for package in "${packages[@]}"; do
    pkg_has_package "$package" || missing+=("$package")
  done
  [[ ${#missing[@]} -gt 0 ]] || return 0

  # Only Ubuntu splits these packages into a disabled-by-default component.
  [[ "$(host_os_id)" == "ubuntu" ]] || return 0
  pkg_manager_is_apt || return 0

  yellow "Ubuntu 当前软件源缺少 ${missing[*]}，尝试启用 universe 仓库。"
  pkg_install software-properties-common
  pkg_enable_universe
  pkg_refresh
}

require_apt_packages_available() {
  local package
  local -a missing=()
  for package in "$@"; do
    pkg_has_package "$package" || missing+=("$package")
  done
  if [[ ${#missing[@]} -gt 0 ]]; then
    red "当前 Debian/Ubuntu 软件源缺少必要软件包: ${missing[*]}"
    red "请检查发行版版本、APT 源组件及镜像完整性。"
    return 1
  fi
}

l2tp_pptp_package_install() {
  pkg_prepare_host
  pkg_refresh
  # Debian 13 (trixie) no longer pulls the legacy ipsec/starter frontend from
  # the strongswan meta package. This installer writes ipsec.conf, so the
  # starter package must be installed explicitly on both Debian and Ubuntu.
  ensure_ubuntu_universe_for_packages xl2tpd strongswan strongswan-starter ppp
  require_apt_packages_available xl2tpd strongswan strongswan-starter ppp
  pkg_install xl2tpd strongswan strongswan-starter ppp iproute2 iptables kmod procps curl ca-certificates
}

# Thin aliases kept for the L2TP/IPsec code paths: the rule grammar lives in
# fw_*, these only name the intent of each call site.
l2tp_pptp_iptables() { fw_iptables "$@"; }
l2tp_pptp_iptables_delete_all() { fw_rule_delete_all "$@"; }
l2tp_pptp_iptables_insert() { fw_rule_insert "$@"; }

l2tp_pptp_firewall_remove_rules() {
  local iface="${1:-}"
  local subnet

  [[ -n "$iface" ]] || return 0

  # Remove both current hardened L2TP/IPsec rules and legacy L2TP/PPTP rules.
  for subnet in 10.99.0.0/24 10.99.1.0/24; do
    l2tp_pptp_iptables_delete_all filter FORWARD \
      -i ppp+ -o "$iface" -s "$subnet" -j ACCEPT || true
    l2tp_pptp_iptables_delete_all filter FORWARD \
      -i "$iface" -o ppp+ -d "$subnet" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT || true
  done
  l2tp_pptp_iptables_delete_all filter FORWARD -i ppp+ -o "$iface" -j ACCEPT || true
  l2tp_pptp_iptables_delete_all filter FORWARD \
    -i "$iface" -o ppp+ -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT || true
  l2tp_pptp_iptables_delete_all mangle FORWARD \
    -i ppp+ -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu || true
  l2tp_pptp_iptables_delete_all mangle FORWARD \
    -o ppp+ -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu || true
  l2tp_pptp_iptables_delete_all filter INPUT \
    -p udp -m multiport --dports 500,4500,1701 -j ACCEPT || true
  l2tp_pptp_iptables_delete_all filter INPUT \
    -p udp -m multiport --dports 500,4500 -j ACCEPT || true
  l2tp_pptp_iptables_delete_all filter INPUT -p esp -j ACCEPT || true
  l2tp_pptp_iptables_delete_all filter INPUT \
    -p udp --dport 1701 -m policy --dir in --pol ipsec -j ACCEPT || true
  l2tp_pptp_iptables_delete_all filter INPUT \
    -p udp --dport 1701 -m policy --dir in --pol none -j DROP || true
  l2tp_pptp_iptables_delete_all filter INPUT -p tcp --dport 1723 -j ACCEPT || true
  l2tp_pptp_iptables_delete_all filter INPUT -p 47 -j ACCEPT || true
  l2tp_pptp_iptables_delete_all nat POSTROUTING \
    -s 10.99.0.0/24 -o "$iface" -j MASQUERADE || true
  l2tp_pptp_iptables_delete_all nat POSTROUTING \
    -s 10.99.1.0/24 -o "$iface" -j MASQUERADE || true
}

l2tp_pptp_firewall_add() {
  local iface="${L2TP_PPTP_IFACE:-}"

  [[ -n "$iface" ]] && ! vpn_is_virtual_interface "$iface" || iface="$(vpn_default_interface || true)"
  [[ -n "$iface" ]] || { red "无法识别公网网卡，无法配置 L2TP/IPsec 转发/NAT。"; return 1; }
  fw_require || return 1
  L2TP_PPTP_IFACE="$iface"

  printf 'net.ipv4.ip_forward=1\n' > "$L2TP_PPTP_SYSCTL"
  if ! sysctl_load_file "$L2TP_PPTP_SYSCTL"; then
    red "无法启用 net.ipv4.ip_forward，VPN 转发不会生效。"
    return 1
  fi

  modprobe l2tp_ppp >/dev/null 2>&1 || true
  modprobe pppol2tp >/dev/null 2>&1 || true

  l2tp_pptp_firewall_remove_rules "$iface"
  l2tp_pptp_iptables_insert filter FORWARD \
    -i ppp+ -o "$iface" -s 10.99.0.0/24 -j ACCEPT || return 1
  l2tp_pptp_iptables_insert filter FORWARD \
    -i "$iface" -o ppp+ -d 10.99.0.0/24 \
    -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT || return 1
  # Clamp TCP MSS on PPP interfaces so IPsec+L2TP overhead does not stall PMTUD.
  l2tp_pptp_iptables_insert mangle FORWARD \
    -i ppp+ -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu || true
  l2tp_pptp_iptables_insert mangle FORWARD \
    -o ppp+ -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu || true

  # Insert order (each insert prepends to position 1):
  #   #1 UDP 500,4500 ACCEPT
  #   #2 ESP ACCEPT
  #   #3 UDP 1701 (IPsec-encapsulated only) ACCEPT
  #   #4 UDP 1701 (unencrypted / non-IPsec) DROP
  l2tp_pptp_iptables_insert filter INPUT \
    -p udp --dport 1701 -m policy --dir in --pol none -j DROP || return 1
  l2tp_pptp_iptables_insert filter INPUT \
    -p udp --dport 1701 -m policy --dir in --pol ipsec -j ACCEPT || return 1
  l2tp_pptp_iptables_insert filter INPUT -p esp -j ACCEPT || return 1
  l2tp_pptp_iptables_insert filter INPUT \
    -p udp -m multiport --dports 500,4500 -j ACCEPT || return 1

  l2tp_pptp_iptables_insert nat POSTROUTING \
    -s 10.99.0.0/24 -o "$iface" -j MASQUERADE || return 1

  l2tp_pptp_iptables -t nat -C POSTROUTING \
    -s 10.99.0.0/24 -o "$iface" -j MASQUERADE >/dev/null 2>&1 || {
    red "未能验证 10.99.0.0/24 的 L2TP/IPsec NAT 规则。"
    return 1
  }
}

l2tp_pptp_firewall_remove() {
  local iface="${L2TP_PPTP_IFACE:-}"
  [[ -n "$iface" ]] || iface="$(vpn_default_interface || true)"
  [[ -n "$iface" ]] || return 0
  l2tp_pptp_firewall_remove_rules "$iface"
}

l2tp_pptp_write_firewall_service() {
  svc_require_units || return 1
  cat > "$L2TP_PPTP_FIREWALL_UNIT" <<EOF
[Unit]
Description=${APP_NAME} L2TP/IPsec forwarding and NAT rules
After=network-online.target firewalld.service
Wants=network-online.target
Before=xl2tpd.service
ConditionPathExists=${L2TP_PPTP_MARKER}

[Service]
Type=oneshot
ExecStart=${INSTALL_SCRIPT} --l2tp-pptp-firewall
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF
  chmod 0644 "$L2TP_PPTP_FIREWALL_UNIT"
}

l2tp_pptp_backup_file() {
  local file="$1" name
  [[ -e "$file" ]] || return 0
  name="$(basename "$file")"
  [[ -e "$L2TP_PPTP_DIR/backup/$name" ]] || cp -a "$file" "$L2TP_PPTP_DIR/backup/$name"
}

l2tp_pptp_write_configs() {
  local psk="$1" tmp_file=""
  mkdir -p "$L2TP_PPTP_DIR/backup" \
    "$(dirname "$L2TP_PPTP_XL2TPD_CONF")" "$(dirname "$L2TP_PPTP_XL2TPD_OPTIONS")" \
    "$(dirname "$L2TP_PPTP_USERS_FILE")" "$(dirname "$L2TP_PPTP_MODULES_FILE")" \
    "$(dirname "$L2TP_PPTP_FIREWALL_UNIT")"
  chmod 0700 "$L2TP_PPTP_DIR" "$L2TP_PPTP_DIR/backup"

  l2tp_pptp_backup_file "$L2TP_PPTP_IPSEC_CONF"
  l2tp_pptp_backup_file "$L2TP_PPTP_IPSEC_SECRETS"
  l2tp_pptp_backup_file "$L2TP_PPTP_XL2TPD_CONF"
  l2tp_pptp_backup_file "$L2TP_PPTP_XL2TPD_OPTIONS"
  touch "$L2TP_PPTP_USERS_FILE"
  chmod 0600 "$L2TP_PPTP_USERS_FILE"

  cat > "$L2TP_PPTP_IPSEC_CONF" <<'EOF'
config setup
  uniqueids=no

conn %default
  keyexchange=ikev1
  authby=secret
  type=transport
  left=%defaultroute
  leftprotoport=17/1701
  right=%any
  rightprotoport=17/%any
  ike=aes256-sha256-modp2048,aes256-sha256-ecp256,aes256-sha1-modp2048,aes128-sha256-modp2048,aes256-sha1-modp1024,aes128-sha1-modp1024!
  esp=aes256-sha256,aes128-sha256,aes256-sha1,aes128-sha1!
  dpdaction=clear
  dpddelay=300s
  rekey=no

conn l2tp-psk
  auto=add
EOF
  tmp_file="$(mktemp "${L2TP_PPTP_IPSEC_SECRETS}.tmp.XXXXXX")"
  chmod 0600 "$tmp_file"
  printf '%%any %%any : PSK "%s"\n' "$psk" > "$tmp_file"
  mv -f -- "$tmp_file" "$L2TP_PPTP_IPSEC_SECRETS"

  cat > "$L2TP_PPTP_XL2TPD_CONF" <<'EOF'
[global]
port = 1701

[lns default]
ip range = 10.99.0.10-10.99.0.99
local ip = 10.99.0.1
require authentication = yes
require chap = yes
refuse pap = yes
name = l2tpd
pppoptfile = /etc/ppp/options.xl2tpd
length bit = yes
EOF
  cat > "$L2TP_PPTP_XL2TPD_OPTIONS" <<'EOF'
name l2tpd
auth
mtu 1400
mru 1400
proxyarp
refuse-pap
refuse-chap
refuse-mschap
require-mschap-v2
noccp
ipcp-accept-local
ipcp-accept-remote
lcp-echo-interval 30
lcp-echo-failure 4
connect-delay 5000
ms-dns 1.1.1.1
ms-dns 8.8.8.8
EOF
  chmod 0600 "$L2TP_PPTP_XL2TPD_OPTIONS"
  cat > "$L2TP_PPTP_MODULES_FILE" <<'EOF'
l2tp_ppp
pppol2tp
EOF
  chmod 0644 "$L2TP_PPTP_MODULES_FILE"
}

l2tp_pptp_ensure_initial_user() {
  local tmp="" init_user="" init_pass=""
  touch "$L2TP_PPTP_USERS_FILE"
  chmod 0600 "$L2TP_PPTP_USERS_FILE"
  if awk -v m="$L2TP_PPTP_USER_MARKER" 'index($0,m)>0 {found=1} END {exit !found}' \
    "$L2TP_PPTP_USERS_FILE" 2>/dev/null; then
    return 0
  fi

  init_user="vpn-$(openssl rand -hex 3)"
  init_pass="$(generate_alnum_secret 20)"
  tmp="$(mktemp "${L2TP_PPTP_USERS_FILE}.tmp.XXXXXX")"
  chmod 0600 "$tmp"
  cat "$L2TP_PPTP_USERS_FILE" > "$tmp"
  printf '"%s" * "%s" * %s\n' \
    "$init_user" "$init_pass" \
    "$L2TP_PPTP_USER_MARKER" >> "$tmp"
  mv -f -- "$tmp" "$L2TP_PPTP_USERS_FILE"
  L2TP_INITIAL_USER="$init_user"
  L2TP_INITIAL_PASS="$init_pass"
  L2TP_PPTP_INITIAL_USER_CREATED="1"
}

l2tp_pptp_strongswan_service() {
  if svc_list_unit_files 2>/dev/null | grep -Eq '^strongswan-starter(\.service)?$'; then
    printf '%s\n' strongswan-starter.service
  elif svc_list_unit_files 2>/dev/null | grep -Eq '^strongswan(\.service)?$'; then
    printf '%s\n' strongswan.service
  fi
}

l2tp_pptp_ipsec_processes_running() {
  pgrep -x charon >/dev/null 2>&1 || pgrep -x starter >/dev/null 2>&1
}

l2tp_pptp_stop_ipsec_clean() {
  local service="${1:-}"
  local attempt candidate

  for candidate in strongswan-starter.service strongswan-swanctl.service strongswan.service; do
    [[ "$candidate" == "$service" ]] && continue
    svc_stop "$candidate" >/dev/null 2>&1 || true
  done
  [[ -z "$service" ]] || svc_stop "$service" >/dev/null 2>&1 || true
  if command -v ipsec >/dev/null 2>&1; then
    ipsec stop >/dev/null 2>&1 || true
  fi
  for attempt in {1..20}; do
    if ! l2tp_pptp_ipsec_processes_running; then
      break
    fi
    sleep 0.1
  done
  if l2tp_pptp_ipsec_processes_running; then
    red "旧的 strongSwan 进程仍在运行，拒绝启动第二个实例。"
    pgrep -a -x charon || true
    pgrep -a -x starter || true
    return 1
  fi
  rm -f /run/charon.pid /run/starter.charon.pid \
    /var/run/charon.pid /var/run/starter.charon.pid
}

l2tp_pptp_start_ipsec() {
  local service=""

  service="$(l2tp_pptp_strongswan_service || true)"
  l2tp_pptp_stop_ipsec_clean "$service" || return 1
  if [[ -n "$service" ]]; then
    svc_enable "$service" >/dev/null 2>&1 || return 1
    svc_start "$service" >/dev/null 2>&1 || return 1
  elif command -v ipsec >/dev/null 2>&1; then
    ipsec start >/dev/null 2>&1 || return 1
  else
    red "未找到 strongSwan starter 服务或 ipsec 命令。"
    return 1
  fi
  sleep 1
  if ! ss -H -lun 2>/dev/null | grep -Eq ':(500|4500)[[:space:]]'; then
    red "strongSwan 启动后未监听 UDP 500/4500。"
    if [[ -n "$service" ]]; then
      svc_logs -u "$service" -n 50 --no-pager 2>/dev/null || true
    fi
    return 1
  fi
}

l2tp_pptp_restart_services() {
  local failed=0

  svc_daemon_reload >/dev/null 2>&1 || true
  if [[ -f "$L2TP_PPTP_FIREWALL_UNIT" ]]; then
    svc_enable "$L2TP_PPTP_FIREWALL_SERVICE" >/dev/null 2>&1 || true
    svc_restart "$L2TP_PPTP_FIREWALL_SERVICE" >/dev/null 2>&1 || \
      svc_start "$L2TP_PPTP_FIREWALL_SERVICE" >/dev/null 2>&1 || {
        red "L2TP/IPsec 转发/NAT 服务启动失败，请检查 ${L2TP_PPTP_FIREWALL_SERVICE} 日志。"
        failed=1
      }
  fi
  if ! l2tp_pptp_start_ipsec; then
    red "strongSwan 服务启动失败，请检查 ipsec statusall 和日志。"
    failed=1
  fi
  if ! svc_enable "$L2TP_PPTP_L2TP_SERVICE" >/dev/null 2>&1 || \
    ! svc_restart "$L2TP_PPTP_L2TP_SERVICE" >/dev/null 2>&1; then
    red "xl2tpd 服务启动失败，请检查 ${L2TP_PPTP_L2TP_SERVICE} 日志。"
    failed=1
  elif ! svc_is_active "$L2TP_PPTP_L2TP_SERVICE"; then
    red "xl2tpd 启动后未保持 active。"
    svc_logs -u "$L2TP_PPTP_L2TP_SERVICE" -n 50 --no-pager 2>/dev/null || true
    failed=1
  fi
  (( failed == 0 ))
}

l2tp_pptp_install() {
  require_root
  L2TP_PPTP_INITIAL_USER_CREATED="0"
  L2TP_INITIAL_USER=""
  L2TP_INITIAL_PASS=""
  l2tp_pptp_package_install
  install_self_script || return 1
  mkdir -p "$L2TP_PPTP_DIR"
  chmod 0700 "$L2TP_PPTP_DIR"
  # Disable legacy pptpd if upgrading from an older installation.
  svc_disable_now "$L2TP_PPTP_PPTP_SERVICE" >/dev/null 2>&1 || true
  local psk iface
  if has_l2tp_pptp_install; then
    l2tp_load_meta || true
  fi
  psk="${L2TP_PPTP_PSK:-}"
  if [[ -z "$psk" ]]; then
    psk="$(openssl rand -hex 20)"
  fi
  iface="${L2TP_PPTP_IFACE:-}"
  if [[ -z "$iface" ]] || vpn_is_virtual_interface "$iface"; then
    iface="$(vpn_default_interface || true)"
  fi
  [[ -n "$iface" ]] || { red "无法识别公网网卡。"; return 1; }
  if [[ -z "${L2TP_PPTP_FORWARD_BEFORE:-}" ]]; then
    L2TP_PPTP_FORWARD_BEFORE="$(sysctl_read net.ipv4.ip_forward)"
    [[ -n "$L2TP_PPTP_FORWARD_BEFORE" ]] || L2TP_PPTP_FORWARD_BEFORE="0"
  fi
  L2TP_PPTP_PSK="$psk"
  L2TP_PPTP_IFACE="$iface"
  l2tp_pptp_write_configs "$psk"
  l2tp_pptp_ensure_initial_user
  l2tp_pptp_write_firewall_service
  l2tp_pptp_firewall_add
  local meta_tmp=""
  meta_tmp="$(mktemp "${L2TP_PPTP_META}.tmp.XXXXXX")"
  chmod 0600 "$meta_tmp"
  printf 'L2TP_PPTP_PSK=%q\nL2TP_PPTP_IFACE=%q\nL2TP_PPTP_FORWARD_BEFORE=%q\n' \
    "$psk" "$iface" "${L2TP_PPTP_FORWARD_BEFORE:-0}" > "$meta_tmp"
  mv -f -- "$meta_tmp" "$L2TP_PPTP_META"
  : > "$L2TP_PPTP_MARKER"
  chmod 0600 "$L2TP_PPTP_MARKER"
  if ! l2tp_pptp_restart_services; then
    rm -f "$L2TP_PPTP_MARKER"
    return 1
  fi
  green "L2TP/IPsec 已安装（已禁用不安全的 PPTP，且已启用 UDP 1701 IPsec 策略保护）。"
  echo "公网网卡: $iface"
  echo "IPsec PSK: $psk"
  echo "端口: UDP 500/4500（IPsec IKE/NAT-T），UDP 1701（仅放行经 IPsec 封装流量）"
  if [[ "$L2TP_PPTP_INITIAL_USER_CREATED" == "1" ]]; then
    echo "随机初始用户名: $L2TP_INITIAL_USER"
    echo "随机初始密码  : $L2TP_INITIAL_PASS"
    yellow "请立即妥善保存以上随机初始密码（不会再次明文打印）。"
  fi
  if ! l2tp_pptp_show_users; then
    yellow "当前还没有 VPN 用户，请在子菜单中选择「增加用户」。"
  fi
}

l2tp_pptp_show_users() {
  local found=0 ip_forward="unknown" nat_status="missing" ipsec_svc="" ipsec_state="unknown"
  if ! has_l2tp_pptp_install; then
    red "L2TP/IPsec 尚未安装"
    return 1
  fi
  l2tp_load_meta || return 1
  ipsec_svc="$(l2tp_pptp_strongswan_service || true)"
  if [[ -n "$ipsec_svc" ]]; then
    ipsec_state="$(svc_active_state "$ipsec_svc" 2>/dev/null || printf 'unknown')"
  fi
  echo "========== L2TP/IPsec =========="
  echo "xl2tpd 状态    : $(svc_active_state "$L2TP_PPTP_L2TP_SERVICE" 2>/dev/null || true)"
  echo "strongSwan 状态: ${ipsec_state}"
  echo "公网网卡       : ${L2TP_PPTP_IFACE:-unknown}"
  ip_forward="$(sysctl_read net.ipv4.ip_forward)"
  [[ -n "$ip_forward" ]] || ip_forward="unknown"
  if [[ -n "${L2TP_PPTP_IFACE:-}" ]] && l2tp_pptp_iptables -t nat -C POSTROUTING \
    -s 10.99.0.0/24 -o "$L2TP_PPTP_IFACE" -j MASQUERADE >/dev/null 2>&1; then
    nat_status="enabled"
  fi
  echo "IPv4 转发      : ${ip_forward}"
  echo "L2TP NAT       : ${nat_status}"
  echo "IPsec PSK      : ${L2TP_PPTP_PSK:-unknown}"
  echo "端口           : UDP 500/4500 + IPsec-only UDP 1701"
  echo "用户:"
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    printf '  %s\n' "${line%% *}"
    found=1
  done < <(awk -v m="$L2TP_PPTP_USER_MARKER" '
    { u=$1; gsub(/^"/, "", u); gsub(/"$/, "", u); if (index($0,m)>0) print u }
  ' "$L2TP_PPTP_USERS_FILE" 2>/dev/null)
  [[ "$found" == "1" ]] || echo "  （暂无）"
}

l2tp_pptp_add_user() {
  require_root
  has_l2tp_pptp_install || { red "请先安装 L2TP/IPsec。"; return 1; }
  local username password password2 tmp
  read -r -p "用户名（仅字母、数字、._-）: " username
  [[ "$username" =~ ^[A-Za-z0-9_.-]{1,32}$ ]] || { red "用户名格式无效。"; return 1; }
  read -r -s -p "密码（至少 8 位，不含空格、引号、反斜杠）: " password; echo
  read -r -s -p "再次输入密码: " password2; echo
  [[ "$password" == "$password2" && ${#password} -ge 8 && ${#password} -le 128 && "$password" != *[[:space:]]* && "$password" != *[[:cntrl:]]* && "$password" != *'"'* && "$password" != *\\* ]] || {
    red "密码不符合要求或两次输入不一致。"; return 1;
  }
  umask 077
  touch "$L2TP_PPTP_USERS_FILE"
  tmp="$(mktemp "${L2TP_PPTP_USERS_FILE}.tmp.XXXXXX")"
  chmod 0600 "$tmp"
  awk -v u="$username" -v m="$L2TP_PPTP_USER_MARKER" '
    { first=$1; gsub(/^"/, "", first); gsub(/"$/, "", first); if (first==u && index($0,m)>0) next; print }
  ' "$L2TP_PPTP_USERS_FILE" > "$tmp"
  printf '"%s" * "%s" * %s\n' "$username" "$password" "$L2TP_PPTP_USER_MARKER" >> "$tmp"
  mv -f -- "$tmp" "$L2TP_PPTP_USERS_FILE"
  green "L2TP/IPsec 用户已添加 / 更新：$username（新连接立即生效，无需中断现有会话）"
}

l2tp_pptp_delete_user() {
  require_root
  has_l2tp_pptp_install || { red "请先安装 L2TP/IPsec。"; return 1; }
  local username tmp
  l2tp_pptp_show_users || true
  read -r -p "请输入要删除的用户名: " username
  [[ "$username" =~ ^[A-Za-z0-9_.-]{1,32}$ ]] || { red "用户名格式无效。"; return 1; }
  tmp="$(mktemp "${L2TP_PPTP_USERS_FILE}.tmp.XXXXXX")"
  chmod 0600 "$tmp"
  awk -v u="$username" -v m="$L2TP_PPTP_USER_MARKER" '
    { first=$1; gsub(/^"/, "", first); gsub(/"$/, "", first); if (first==u && index($0,m)>0) next; print }
  ' "$L2TP_PPTP_USERS_FILE" > "$tmp"
  if cmp -s "$tmp" "$L2TP_PPTP_USERS_FILE"; then
    rm -f -- "$tmp"
    red "未找到由本工具箱管理的用户：$username"
    return 1
  fi
  mv -f -- "$tmp" "$L2TP_PPTP_USERS_FILE"
  green "L2TP/IPsec 用户已删除：$username（已生效）"
}

l2tp_pptp_uninstall() {
  require_root
  local confirm="${1:-confirm}" backup name tmp file ipsec_service
  has_l2tp_pptp_install || { red "L2TP/IPsec 尚未安装"; return 1; }
  if [[ "$confirm" != "all" ]]; then
    read -r -p "确认卸载 L2TP/IPsec？[y/N]: " confirm
    [[ "$confirm" =~ ^[Yy]$ ]] || return 0
  fi
  l2tp_load_meta || true
  # Stop services before restoring shared configuration files (including legacy pptpd cleanup).
  svc_disable_now "$L2TP_PPTP_FIREWALL_SERVICE" \
    "$L2TP_PPTP_L2TP_SERVICE" "$L2TP_PPTP_PPTP_SERVICE" >/dev/null 2>&1 || true
  for ipsec_service in strongswan-starter.service strongswan-swanctl.service strongswan.service; do
    svc_disable_now "$ipsec_service" >/dev/null 2>&1 || true
  done
  ipsec_service="$(l2tp_pptp_strongswan_service || true)"
  l2tp_pptp_stop_ipsec_clean "$ipsec_service" || true
  l2tp_pptp_firewall_remove
  if [[ -f "$L2TP_PPTP_USERS_FILE" ]]; then
    tmp="$(mktemp "${L2TP_PPTP_USERS_FILE}.tmp.XXXXXX")"
    chmod 0600 "$tmp"
    awk -v m="$L2TP_PPTP_USER_MARKER" 'index($0,m)==0 {print}' "$L2TP_PPTP_USERS_FILE" > "$tmp"
    mv -f -- "$tmp" "$L2TP_PPTP_USERS_FILE"
  fi
  for name in ipsec.conf ipsec.secrets xl2tpd.conf options.xl2tpd pptpd.conf pptpd-options; do
    backup="$L2TP_PPTP_DIR/backup/$name"
    case "$name" in
      ipsec.conf) file="$L2TP_PPTP_IPSEC_CONF" ;;
      ipsec.secrets) file="$L2TP_PPTP_IPSEC_SECRETS" ;;
      xl2tpd.conf) file="$L2TP_PPTP_XL2TPD_CONF" ;;
      options.xl2tpd) file="$L2TP_PPTP_XL2TPD_OPTIONS" ;;
      pptpd.conf) file="$L2TP_PPTP_PPTPD_CONF" ;;
      pptpd-options) file="$L2TP_PPTP_PPTPD_OPTIONS" ;;
    esac
    if [[ -f "$backup" ]]; then
      cp -a "$backup" "$file"
    elif [[ "$name" != pptpd* ]]; then
      rm -f "$file"
    fi
  done
  rm -f "$L2TP_PPTP_SYSCTL"
  rm -f "$L2TP_PPTP_MODULES_FILE" "$L2TP_PPTP_FIREWALL_UNIT"
  if [[ -f "$L2TP_PPTP_PPTPD_SOURCE_MARKER" ]]; then
    rm -f /usr/sbin/pptpd /usr/sbin/pptpctrl /usr/sbin/bcrelay "$L2TP_PPTP_PPTPD_UNIT"
  fi
  if [[ "${L2TP_PPTP_FORWARD_BEFORE:-1}" == "0" ]]; then
    sysctl_write net.ipv4.ip_forward=0 || true
  fi
  svc_daemon_reload >/dev/null 2>&1 || true
  sysctl_apply_all || true
  rm -rf "$L2TP_PPTP_DIR"
  green "L2TP/IPsec 已卸载（发行版软件包未自动删除）。"
}

l2tp_pptp_menu() {
  local choice=""
  while true; do
    clear || true
    cat <<'EOF'
========== L2TP/IPsec 管理 ==========
1) 安装 / 重装
2) 查看状态 / PSK / 用户
3) 增加用户
4) 删除用户
5) 重启服务
6) 卸载
0) 返回
EOF
    read -r -p "请选择 [0-6]: " choice || break
    case "$choice" in
      1) run_locked_menu_action l2tp_pptp_install; pause ;;
      2) run_menu_action l2tp_pptp_show_users; pause ;;
      3) run_locked_menu_action l2tp_pptp_add_user; pause ;;
      4) run_locked_menu_action l2tp_pptp_delete_user; pause ;;
      5) run_locked_menu_action l2tp_pptp_restart_services; pause ;;
      6) run_locked_menu_action l2tp_pptp_uninstall; pause ;;
      0) return ;;
      *) yellow "无效选项"; pause ;;
    esac
  done
}

socks5_package_install() {
  pkg_prepare_host
  pkg_refresh
  pkg_install curl ca-certificates tar gzip python3 iproute2 iptables
  install_sing_box
}

socks5_prepare_service_account() {
  if acct_ensure_group_created "$SOCKS5_SERVICE_GROUP"; then
    SOCKS5_SERVICE_GROUP_CREATED="1"
  fi
  if acct_ensure_user_created "$SOCKS5_SERVICE_USER" "$SOCKS5_SERVICE_GROUP" /nonexistent; then
    SOCKS5_SERVICE_USER_CREATED="1"
  fi
}

socks5_write_config() {
  local port="${1:-${SOCKS5_PORT:-}}" listen_addr=""
  [[ "$port" =~ ^[0-9]+$ ]] || { red "SOCKS5 端口状态无效。"; return 1; }
  [[ -f "$SOCKS5_USERS_FILE" ]] || : > "$SOCKS5_USERS_FILE"
  listen_addr="$(public_sing_box_listen_addr)"

  python3 - "$SOCKS5_USERS_FILE" "$SOCKS5_CONFIG" "$port" "$listen_addr" <<'PY'
import json
import os
import secrets
import sys
import tempfile

users_path, config_path, port_text, listen_addr = sys.argv[1:]
users = []
with open(users_path, "r", encoding="utf-8") as source:
    for number, raw in enumerate(source, 1):
        raw = raw.rstrip("\n")
        if not raw:
            continue
        try:
            username, password = raw.split("\t", 1)
        except ValueError as exc:
            raise SystemExit(f"invalid SOCKS5 user record at line {number}") from exc
        users.append({"username": username, "password": password})

if not users:
    users.append({"username": "__disabled__", "password": secrets.token_urlsafe(48)})

config = {
    "log": {"level": "info", "timestamp": True},
    "dns": {"servers": [{"type": "local", "tag": "local"}]},
    "inbounds": [
        {
            "type": "socks",
            "tag": "socks-in",
            "listen": listen_addr,
            "listen_port": int(port_text),
            "users": users,
        }
    ],
    "outbounds": [{"type": "direct", "tag": "direct"}],
    "route": {
        "default_domain_resolver": "local",
        "rules": [{"ip_is_private": True, "action": "reject"}],
        "final": "direct",
    },
}

directory = os.path.dirname(config_path)
fd, temporary = tempfile.mkstemp(prefix=".config.json.", dir=directory)
try:
    with os.fdopen(fd, "w", encoding="utf-8") as output:
        json.dump(config, output, ensure_ascii=False, indent=2)
        output.write("\n")
        output.flush()
        os.fsync(output.fileno())
    os.chmod(temporary, 0o640)
    os.replace(temporary, config_path)
finally:
    if os.path.exists(temporary):
        os.unlink(temporary)
PY

  chown "root:${SOCKS5_SERVICE_GROUP}" "$SOCKS5_CONFIG"
  chmod 0640 "$SOCKS5_CONFIG"
  chown "root:root" "$SOCKS5_USERS_FILE"
  chmod 0600 "$SOCKS5_USERS_FILE"
}

socks5_ensure_initial_user() {
  local init_user="" init_pass="" tmp=""
  [[ -s "$SOCKS5_USERS_FILE" ]] && return 0
  init_user="socks-$(openssl rand -hex 3)"
  init_pass="$(generate_alnum_secret 20)"
  tmp="$(mktemp "${SOCKS5_USERS_FILE}.tmp.XXXXXX")"
  chmod 0600 "$tmp"
  printf '%s\t%s\n' "$init_user" "$init_pass" > "$tmp"
  chown "root:root" "$tmp"
  mv -f -- "$tmp" "$SOCKS5_USERS_FILE"
  SOCKS5_INITIAL_USER="$init_user"
  SOCKS5_INITIAL_PASS="$init_pass"
  SOCKS5_INITIAL_USER_CREATED="1"
}

socks5_write_service() {
  svc_require_units || return 1
  cat > "$SOCKS5_UNIT" <<EOF
[Unit]
Description=${APP_NAME} authenticated SOCKS5 service
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=${SOCKS5_SERVICE_USER}
Group=${SOCKS5_SERVICE_GROUP}
ExecStartPre=+${INSTALL_BIN} -d -o root -g root -m 0711 ${STATE_DIR}
ExecStart=${SING_BOX_BIN} run -c ${SOCKS5_CONFIG}
Restart=on-failure
RestartSec=3s
UMask=0027
LimitNOFILE=262144
TasksMax=4096
NoNewPrivileges=true
PrivateTmp=true
PrivateDevices=true
ProtectHome=true
ProtectSystem=strict
ProtectControlGroups=true
ProtectKernelModules=true
ProtectKernelTunables=true
ProtectKernelLogs=true
CapabilityBoundingSet=
LockPersonality=true
MemoryDenyWriteExecute=true
RestrictRealtime=true
RestrictSUIDSGID=true
RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6 AF_NETLINK
SystemCallArchitectures=native

[Install]
WantedBy=multi-user.target
EOF
  chmod 0644 "$SOCKS5_UNIT"
}

socks5_validate_config() {
  "$SING_BOX_BIN" check -c "$SOCKS5_CONFIG"
}

socks5_validate_runtime_access() {
  if ! acct_can_read_as "$SOCKS5_SERVICE_USER" "$SOCKS5_CONFIG"; then
    red "SOCKS5 服务账户无法读取配置，请检查状态目录逐级权限。"
    return 1
  fi
}

socks5_cleanup_legacy_dante() {
  local username uid shell_path
  has_legacy_socks5_install || return 0
  yellow "检测到旧版 Dante SOCKS5，正在迁移到跨发行版 sing-box 独立服务。"
  svc_disable_now "$SOCKS5_LEGACY_SERVICE" >/dev/null 2>&1 || true
  if [[ -f "$SOCKS5_LEGACY_USERS_FILE" ]]; then
    while IFS= read -r username; do
      [[ "$username" =~ ^[A-Za-z0-9_.-]{1,32}$ ]] || continue
      if command -v getent >/dev/null 2>&1; then
        uid="$(getent passwd "$username" 2>/dev/null | cut -d: -f3 || true)"
        shell_path="$(getent passwd "$username" 2>/dev/null | cut -d: -f7 || true)"
      else
        uid="$(awk -F: -v u="$username" '$1==u {print $3; exit}' /etc/passwd 2>/dev/null || true)"
        shell_path="$(awk -F: -v u="$username" '$1==u {print $7; exit}' /etc/passwd 2>/dev/null || true)"
      fi
      # Guard against deleting privileged or interactive login accounts.
      if [[ "$uid" =~ ^[0-9]+$ && "$uid" -ge 1000 && ( "$shell_path" == */nologin || "$shell_path" == */false ) ]]; then
        acct_delete_user "$username"
      fi
    done < "$SOCKS5_LEGACY_USERS_FILE"
  fi
  if [[ -f "$SOCKS5_LEGACY_CONFIG_BACKUP" ]]; then
    cp -a "$SOCKS5_LEGACY_CONFIG_BACKUP" "$SOCKS5_LEGACY_CONFIG"
  else
    rm -f "$SOCKS5_LEGACY_CONFIG"
  fi
  rm -f "$SOCKS5_LEGACY_USERS_FILE" "$SOCKS5_MARKER"
  yellow "旧版系统账户密码无法安全迁移，请安装完成后重新增加 SOCKS5 用户。"
}

socks5_firewall_add() {
  local port="${1:-}"
  [[ -n "$port" ]] || return 0
  fw_allow_input_tcp "$port" >/dev/null 2>&1 || true
  if command -v ufw >/dev/null 2>&1 && LC_ALL=C ufw status 2>/dev/null | grep -Fq 'Status: active'; then
    ufw allow "${port}/tcp" >/dev/null 2>&1 || true
  elif command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
    firewall-cmd --permanent --add-port="${port}/tcp" >/dev/null 2>&1 || true
    firewall-cmd --reload >/dev/null 2>&1 || true
  fi
}

socks5_firewall_remove() {
  local port="${1:-}"
  [[ -n "$port" ]] || return 0
  fw_deny_input_tcp "$port" >/dev/null 2>&1 || true
  chain_close_firewall_port "$port" >/dev/null 2>&1 || true
}

socks5_install() {
  require_root
  SOCKS5_INITIAL_USER_CREATED="0"
  SOCKS5_INITIAL_USER=""
  SOCKS5_INITIAL_PASS=""
  socks5_package_install
  local port input_port old_port="" was_legacy=0 attempt
  if has_legacy_socks5_install; then
    socks5_load_meta || true
    old_port="${SOCKS5_PORT:-}"
    was_legacy=1
  elif has_socks5_install; then
    socks5_load_meta || true
    old_port="${SOCKS5_PORT:-}"
  fi
  port="${SOCKS5_PORT:-$SOCKS5_DEFAULT_PORT}"
  read -r -p "SOCKS5 监听端口 [${port}]: " input_port
  port="${input_port:-$port}"
  if [[ ! "$port" =~ ^[0-9]+$ ]] || (( port < 1024 || port > 65535 )); then
    red "端口必须在 1024-65535。"
    return 1
  fi
  if port_in_use "$port" && [[ "${SOCKS5_PORT:-}" != "$port" ]]; then
    red "TCP 端口 $port 已被占用。"
    show_port_usage "$port"
    return 1
  fi

  if [[ "$was_legacy" == "1" ]]; then
    socks5_cleanup_legacy_dante
  fi

  ensure_dual_stack_ipv6_bind
  mkdir -p "$SOCKS5_DIR"
  state_dir_allow_service_traversal
  socks5_prepare_service_account
  chown "root:${SOCKS5_SERVICE_GROUP}" "$SOCKS5_DIR"
  chmod 0750 "$SOCKS5_DIR"
  touch "$SOCKS5_USERS_FILE"
  chmod 0600 "$SOCKS5_USERS_FILE"
  socks5_ensure_initial_user
  socks5_write_config "$port"
  socks5_validate_config
  socks5_write_service
  socks5_validate_runtime_access
  local meta_tmp=""
  meta_tmp="$(mktemp "${SOCKS5_META}.tmp.XXXXXX")"
  chmod 0600 "$meta_tmp"
  printf 'SOCKS5_PORT=%q\nSOCKS5_SERVICE_USER_CREATED=%q\nSOCKS5_SERVICE_GROUP_CREATED=%q\n' \
    "$port" "$SOCKS5_SERVICE_USER_CREATED" "$SOCKS5_SERVICE_GROUP_CREATED" > "$meta_tmp"
  mv -f -- "$meta_tmp" "$SOCKS5_META"
  if [[ -n "$old_port" && "$old_port" != "$port" ]]; then
    socks5_firewall_remove "$old_port"
  fi
  socks5_firewall_add "$port"
  svc_daemon_reload >/dev/null 2>&1 || true
  svc_enable "$SOCKS5_SERVICE" >/dev/null 2>&1 || true
  svc_restart "$SOCKS5_SERVICE"
  local started=0
  for attempt in $(seq 1 5); do
    if svc_is_active "$SOCKS5_SERVICE"; then
      started=1
      break
    fi
    sleep 1
  done
  if [[ "$started" != "1" ]]; then
    svc_logs -u "$SOCKS5_SERVICE" -n 50 --no-pager 2>/dev/null || true
    red "SOCKS5 服务启动失败。"
    return 1
  fi
  : > "$SOCKS5_MARKER"
  chmod 0600 "$SOCKS5_MARKER"
  green "SOCKS5 已安装：$(public_sing_box_listen_addr):$port（sing-box 独立服务，用户名密码认证）"
  if [[ "$SOCKS5_INITIAL_USER_CREATED" == "1" ]]; then
    echo "随机初始用户名: $SOCKS5_INITIAL_USER"
    echo "随机初始密码  : $SOCKS5_INITIAL_PASS"
  fi
  socks5_show
}

socks5_show() {
  local sb_ver=""
  if has_legacy_socks5_install; then
    socks5_load_meta || true
    echo "========== SOCKS5 =========="
    echo "状态: $(svc_active_state "$SOCKS5_LEGACY_SERVICE" 2>/dev/null || true)"
    echo "监听: 0.0.0.0:${SOCKS5_PORT:-unknown}"
    echo "内核: Dante（旧版）"
    echo "用户:"
    if [[ -s "$SOCKS5_LEGACY_USERS_FILE" ]]; then sed 's/^/  /' "$SOCKS5_LEGACY_USERS_FILE"; else echo "  （暂无）"; fi
    yellow "这是旧版 Dante 安装，请选择「安装 / 重装」迁移到跨系统 sing-box 服务。"
    return 0
  fi
  has_socks5_install || { red "SOCKS5 尚未安装"; return 1; }
  socks5_load_meta || return 1
  sb_ver="$(sing_box_installed_version || printf '%s' "$SING_BOX_VERSION")"
  echo "========== SOCKS5 =========="
  echo "状态: $(svc_active_state "$SOCKS5_SERVICE" 2>/dev/null || true)"
  echo "监听: $(public_sing_box_listen_addr):${SOCKS5_PORT:-unknown}"
  echo "内核: sing-box ${sb_ver}（独立 systemd 服务）"
  if [[ -s "$SOCKS5_USERS_FILE" ]]; then
    while IFS=$'\t' read -r username password; do
      [[ -n "$username" ]] || continue
      printf '认证: %s %s\n' "$username" "$password"
    done < "$SOCKS5_USERS_FILE"
  else
    echo "认证: （暂无）"
  fi
}

socks5_add_user() {
  require_root
  if has_legacy_socks5_install; then
    red "检测到旧版 Dante，请先执行「安装 / 重装」完成迁移。"
    return 1
  fi
  has_socks5_install || { red "请先安装 SOCKS5。"; return 1; }
  local username password password2 tmp
  read -r -p "SOCKS5 用户名（仅字母、数字、._-）: " username
  [[ "$username" =~ ^[A-Za-z0-9_.-]{1,32}$ ]] || { red "用户名格式无效。"; return 1; }
  read -r -s -p "密码（8-255 位，不含空格与控制字符）: " password; echo
  read -r -s -p "再次输入密码: " password2; echo
  [[ "$password" == "$password2" && ${#password} -ge 8 && ${#password} -le 255 && "$password" != *[[:space:]]* && "$password" != *[[:cntrl:]]* ]] || {
    red "密码不符合要求或两次输入不一致。"; return 1;
  }
  tmp="$(mktemp "${SOCKS5_USERS_FILE}.tmp.XXXXXX")"
  chmod 0600 "$tmp"
  awk -F '\t' -v u="$username" '$1 != u {print}' "$SOCKS5_USERS_FILE" > "$tmp"
  printf '%s\t%s\n' "$username" "$password" >> "$tmp"
  chown "root:root" "$tmp"
  mv -f -- "$tmp" "$SOCKS5_USERS_FILE"
  socks5_load_meta || return 1
  socks5_write_config "$SOCKS5_PORT"
  socks5_validate_config
  svc_restart "$SOCKS5_SERVICE"
  green "SOCKS5 用户已添加：$username"
}

socks5_delete_user() {
  require_root
  if has_legacy_socks5_install; then
    red "检测到旧版 Dante，请先执行「安装 / 重装」完成迁移。"
    return 1
  fi
  has_socks5_install || { red "请先安装 SOCKS5。"; return 1; }
  local username tmp
  socks5_show || true
  read -r -p "请输入要删除的 SOCKS5 用户: " username
  [[ "$username" =~ ^[A-Za-z0-9_.-]{1,32}$ ]] || { red "用户名格式无效。"; return 1; }
  if ! awk -F '\t' -v u="$username" '$1 == u {found=1} END {exit !found}' "$SOCKS5_USERS_FILE"; then
    red "未找到由本工具箱管理的用户：$username"
    return 1
  fi
  tmp="$(mktemp "${SOCKS5_USERS_FILE}.tmp.XXXXXX")"
  chmod 0600 "$tmp"
  awk -F '\t' -v u="$username" '$1 != u {print}' "$SOCKS5_USERS_FILE" > "$tmp"
  chown "root:root" "$tmp"
  mv -f -- "$tmp" "$SOCKS5_USERS_FILE"
  socks5_load_meta || return 1
  socks5_write_config "$SOCKS5_PORT"
  socks5_validate_config
  svc_restart "$SOCKS5_SERVICE"
  green "SOCKS5 用户已删除：$username"
}

socks5_uninstall() {
  require_root
  local confirm="${1:-confirm}" legacy=0
  if has_legacy_socks5_install; then
    legacy=1
  elif ! has_socks5_install; then
    red "SOCKS5 尚未安装"
    return 1
  fi
  if [[ "$confirm" != "all" ]]; then
    read -r -p "确认卸载 SOCKS5？[y/N]: " confirm
    [[ "$confirm" =~ ^[Yy]$ ]] || return 0
  fi
  socks5_load_meta || true
  [[ -n "${SOCKS5_PORT:-}" ]] && socks5_firewall_remove "$SOCKS5_PORT"
  if [[ "$legacy" == "1" ]]; then
    socks5_cleanup_legacy_dante
  else
    svc_disable_now "$SOCKS5_SERVICE" >/dev/null 2>&1 || true
    rm -f "$SOCKS5_UNIT"
  fi
  rm -rf "$SOCKS5_DIR"
  svc_daemon_reload >/dev/null 2>&1 || true
  if [[ "${SOCKS5_SERVICE_USER_CREATED:-0}" == "1" ]]; then
    acct_delete_user "$SOCKS5_SERVICE_USER"
  fi
  if [[ "${SOCKS5_SERVICE_GROUP_CREATED:-0}" == "1" ]]; then
    acct_delete_group "$SOCKS5_SERVICE_GROUP"
  fi
  green "SOCKS5 已卸载（共享 sing-box 二进制未删除）。"
}

socks5_restart() {
  if has_legacy_socks5_install; then
    svc_restart "$SOCKS5_LEGACY_SERVICE"
  elif has_socks5_install; then
    socks5_validate_config
    svc_restart "$SOCKS5_SERVICE"
  else
    red "SOCKS5 尚未安装"
    return 1
  fi
}

socks5_menu() {
  local choice=""
  while true; do
    clear || true
    cat <<'EOF'
========== SOCKS5 管理 ==========
1) 安装 / 重装
2) 查看状态 / 用户
3) 增加用户
4) 删除用户
5) 重启服务
6) 卸载
0) 返回
EOF
    read -r -p "请选择 [0-6]: " choice || break
    case "$choice" in
      1) run_locked_menu_action socks5_install; pause ;;
      2) run_menu_action socks5_show; pause ;;
      3) run_locked_menu_action socks5_add_user; pause ;;
      4) run_locked_menu_action socks5_delete_user; pause ;;
      5) run_locked_menu_action socks5_restart; pause ;;
      6) run_locked_menu_action socks5_uninstall; pause ;;
      0) return ;;
      *) yellow "无效选项"; pause ;;
    esac
  done
}

uninstall_menu() {
  local choice

  if ! load_state && ! has_l2tp_pptp_install && ! has_any_socks5_install; then
    red "未检测到安装记录"
    return
  fi

  echo "请选择卸载方式："
  echo "1) 卸载全部"
  if has_hy2_install; then
    echo "2) 仅卸载 Hysteria2"
  fi
  if has_anytls_install; then
    echo "3) 仅卸载 AnyTLS"
  fi
  if has_ss2022_install; then
    echo "4) 仅卸载 Shadowsocks-2022"
  fi
  if has_argo_install; then
    echo "5) 仅卸载 Argo / Cloudflare Tunnel"
  fi
  if has_l2tp_pptp_install; then
    echo "6) 仅卸载 L2TP/IPsec"
  fi
  if has_any_socks5_install; then
    echo "7) 仅卸载 SOCKS5"
  fi
  echo "0) 返回"
  read -r -p "请选择: " choice || return 0

  case "$choice" in
    1) uninstall_all ;;
    2)
      if has_hy2_install; then
        uninstall_hysteria2
      fi
      ;;
    3)
      if has_anytls_install; then
        uninstall_anytls
      fi
      ;;
    4)
      if has_ss2022_install; then
        uninstall_ss2022
      fi
      ;;
    5)
      if has_argo_install; then
        uninstall_argo
      fi
      ;;
    6)
      if has_l2tp_pptp_install; then
        l2tp_pptp_uninstall
      fi
      ;;
    7)
      if has_any_socks5_install; then
        socks5_uninstall
      fi
      ;;
    *)
      ;;
  esac
}

show_status() {
  local argo_refresh_path_status argo_refresh_status bbr_cc bbr_qdisc bin kernel sing_box_status nginx_status sub_status argo_status vpngate_status tcp_ports udp_ports l2tp_status ipsec_svc ipsec_status socks5_status chain_port

  load_state || true

  kernel="$(uname -r 2>/dev/null || true)"
  sing_box_status="$(svc_active_state "$SING_BOX_SERVICE" 2>/dev/null || true)"
  nginx_status="$(svc_active_state nginx 2>/dev/null || true)"
  sub_status="$(svc_active_state "$SUB_SERVICE" 2>/dev/null || true)"
  argo_status="$(svc_active_state "$ARGO_SERVICE" 2>/dev/null || true)"
  vpngate_status="$(svc_active_state "$VPNGATE_SERVICE" 2>/dev/null || true)"
  argo_refresh_status="$(svc_active_state "$ARGO_REFRESH_TIMER" 2>/dev/null || true)"
  argo_refresh_path_status="$(svc_active_state "$ARGO_REFRESH_PATH" 2>/dev/null || true)"
  if has_l2tp_pptp_install; then
    l2tp_status="$(svc_active_state "$L2TP_PPTP_L2TP_SERVICE" 2>/dev/null || true)"
    ipsec_svc="$(l2tp_pptp_strongswan_service || true)"
    ipsec_status="${ipsec_svc:+$(svc_active_state "$ipsec_svc" 2>/dev/null || true)}"
    l2tp_status="${l2tp_status:-unknown} / strongSwan:${ipsec_status:-unknown}"
  else
    l2tp_status="disabled"
  fi
  if has_socks5_install; then
    socks5_load_meta || true
    socks5_status="$(svc_active_state "$SOCKS5_SERVICE" 2>/dev/null || true)"
  elif has_legacy_socks5_install; then
    socks5_load_meta || true
    socks5_status="$(svc_active_state "$SOCKS5_LEGACY_SERVICE" 2>/dev/null || true) (legacy)"
  else
    socks5_status="disabled"
  fi
  bbr_cc="$(sysctl_read net.ipv4.tcp_congestion_control)"
  bbr_qdisc="$(sysctl_read net.core.default_qdisc)"

  echo "version      : ${APP_VERSION}"
  echo "install_mode : ${INSTALL_MODE:-unknown}"
  echo "target_port  : ${TARGET_PORT:-unknown}"
  echo "hy2_port     : ${HY2_PORT:-unknown}"
  echo "anytls_port  : ${ANYTLS_PORT:-unknown}"
  echo "ss2022_port  : ${SS2022_PORT:-unknown}"
  echo "ss2022_cipher: ${SS2022_CIPHER:-unknown}"
  echo "sub_port     : ${SUB_PORT:-unknown}"
  echo "argo_local   : ${ARGO_LOCAL_PORT:-unknown}"
  echo "argo_domain  : ${ARGO_DOMAIN:-pending}"
  echo "argo_proto   : ${ARGO_PROTOCOL:-http2}"
  echo "argo_edge_ip : ${ARGO_EDGE_IP_VERSION:-auto}"
  echo "argo_edge    : $(normalize_argo_edge_server; printf '%s' "$ARGO_EDGE_SERVER"):443"
  echo "argo_sni     : $(normalize_argo_edge_sni; printf '%s' "${ARGO_EDGE_SNI_MODE}${ARGO_EDGE_SNI:+ (${ARGO_EDGE_SNI})}")"
  echo "kernel       : ${kernel:-unknown}"
  echo "sing-box     : ${sing_box_status:-unknown}"
  echo "nginx        : ${nginx_status:-unknown}"
  echo "vless        : $(has_vless_install && printf 'enabled' || printf 'disabled')"
  echo "vless-chain  : $(has_chain_vless_install && printf '%s ports' "$(chain_profile_count)" || printf 'disabled')"
  echo "hysteria2    : $(has_hy2_install && printf 'enabled' || printf 'disabled')"
  echo "anytls       : $(has_anytls_install && printf 'enabled' || printf 'disabled')"
  echo "ss2022       : $(has_ss2022_install && printf 'enabled' || printf 'disabled')"
  echo "subscription : ${sub_status:-unknown}"
  echo "argo         : ${argo_status:-unknown}"
  echo "egress-pool  : ${vpngate_status:-unknown}"
  echo "l2tp/ipsec   : ${l2tp_status:-unknown}"
  echo "socks5       : ${socks5_status:-unknown}${SOCKS5_PORT:+ (port ${SOCKS5_PORT})}"
  echo "argo_mode    : ${ARGO_TUNNEL_MODE:-quick}${ARGO_FIXED_DOMAIN:+ (${ARGO_FIXED_DOMAIN})}"
  echo "argo_refresh : timer=${argo_refresh_status:-unknown}, path=${argo_refresh_path_status:-unknown}"
  echo "tcp_cc       : ${bbr_cc:-unknown}"
  echo "qdisc        : ${bbr_qdisc:-unknown}"
  echo

  if bin="$(sing_box_cmd 2>/dev/null)"; then
    echo "sing-box version:"
    "$bin" version | head -n 1 || true
    echo
  fi

  if [[ -x "$CLOUDFLARED_BIN" ]]; then
    echo "cloudflared version:"
    "$CLOUDFLARED_BIN" version | head -n 1 || true
    echo
  fi

  echo "监听端口："
  tcp_ports="80|443|${TARGET_PORT:-$DEFAULT_TARGET_PORT}"
  if [[ -n "${ANYTLS_PORT:-}" ]]; then
    tcp_ports="${tcp_ports}|${ANYTLS_PORT}"
  fi
  if [[ -n "${SS2022_PORT:-}" ]]; then
    tcp_ports="${tcp_ports}|${SS2022_PORT}"
  fi
  if [[ -n "${SUB_PORT:-}" ]]; then
    tcp_ports="${tcp_ports}|${SUB_PORT}"
  fi
  if [[ -n "${ARGO_LOCAL_PORT:-}" ]]; then
    tcp_ports="${tcp_ports}|${ARGO_LOCAL_PORT}"
  fi
  if has_chain_vless_install; then
    while IFS= read -r chain_port; do
      tcp_ports="${tcp_ports}|${chain_port}"
    done < <(chain_profiles_json | jq -r '.[].listen_port')
  fi
  if has_any_socks5_install && [[ -n "${SOCKS5_PORT:-}" ]]; then
    tcp_ports="${tcp_ports}|${SOCKS5_PORT}"
  fi
  ss -ltnp | grep -E "(:|\\])(${tcp_ports})\\b" || true
  udp_ports=""
  if [[ -n "${HY2_PORT:-}" ]]; then
    udp_ports="${HY2_PORT}"
  fi
  if [[ -n "${SS2022_PORT:-}" ]]; then
    udp_ports="${udp_ports:+${udp_ports}|}${SS2022_PORT}"
  fi
  if has_l2tp_pptp_install; then
    udp_ports="${udp_ports:+${udp_ports}|}500|4500|1701"
  fi
  if [[ -n "$udp_ports" ]]; then
    ss -lunp | grep -E "(:|\\])(${udp_ports})\\b" || true
  fi
  echo

  if [[ -d "$BACKUP_ROOT" ]]; then
    echo "备份目录："
    find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort || true
  fi
}

restart_services() {
  local has_core_state=0
  if load_state; then
    has_core_state=1
  elif ! has_l2tp_pptp_install && ! has_any_socks5_install; then
    red "未检测到安装记录"
    return
  fi

  if [[ "$has_core_state" == "1" ]]; then
    enable_bbr
    if vless_uses_local_nginx; then
      svc_restart nginx
    fi
    if has_sing_box_protocol_install; then
      write_sing_box_config
    fi
    if has_argo_install; then
      write_argo_service
      svc_daemon_reload
      svc_enable "$ARGO_SERVICE" >/dev/null 2>&1 || true
      enable_argo_refresh_automation
      svc_restart "$ARGO_SERVICE"
      ARGO_DOMAIN=""
      refresh_argo_domain || true
      build_argo_share_files "0" || true
      save_state
    fi
    if has_vpngate_install; then
      write_vpngate_service
      svc_daemon_reload
      svc_enable "$VPNGATE_SERVICE" >/dev/null 2>&1 || true
      svc_restart "$VPNGATE_SERVICE"
    fi
    refresh_subscription_service
  fi
  if has_l2tp_pptp_install; then
    l2tp_load_meta || true
    l2tp_pptp_firewall_add
    l2tp_pptp_restart_services
  fi
  if has_any_socks5_install; then
    socks5_restart >/dev/null 2>&1 || true
  fi
  green "服务已重启"
}

show_logs() {
  local ipsec_svc=""
  if ! load_state && ! has_l2tp_pptp_install && ! has_any_socks5_install; then
    red "未检测到安装记录"
    return
  fi

  if has_sing_box_protocol_install; then
    echo "========== sing-box 日志（最近 80 行） =========="
    svc_logs -u "$SING_BOX_SERVICE" -n 80 --no-pager 2>/dev/null || true
  fi

  if vless_uses_local_nginx; then
    echo
    echo "========== nginx 错误日志（最近 50 行） =========="
    if [[ -f /var/log/nginx/error.log ]]; then
      tail -n 50 /var/log/nginx/error.log || true
    else
      echo "未找到 /var/log/nginx/error.log"
    fi
  fi

  if has_argo_install; then
    echo
    echo "========== Argo / cloudflared 日志（最近 50 行） =========="
    svc_logs -u "$ARGO_SERVICE" -n 50 --no-pager 2>/dev/null || true
    echo
    echo "========== Argo 自动刷新日志（最近 50 行） =========="
    svc_logs -u "$ARGO_REFRESH_SERVICE" -n 50 --no-pager 2>/dev/null || true
  fi

  if has_subscription_service; then
    echo
    echo "========== 智能订阅服务日志（最近 50 行） =========="
    svc_logs -u "$SUB_SERVICE" -n 50 --no-pager 2>/dev/null || true
  fi

  if has_vpngate_install; then
    echo
    echo "========== 智能出口池日志（最近 50 行） =========="
    svc_logs -u "$VPNGATE_SERVICE" -n 50 --no-pager 2>/dev/null || true
  fi

  if has_l2tp_pptp_install; then
    echo
    echo "========== L2TP/IPsec 日志（最近 80 行） =========="
    ipsec_svc="$(l2tp_pptp_strongswan_service || printf 'strongswan-starter.service')"
    svc_logs -u "$L2TP_PPTP_L2TP_SERVICE" -u "$ipsec_svc" -n 80 --no-pager 2>/dev/null || true
  fi

  if has_any_socks5_install; then
    echo
    echo "========== SOCKS5 日志（最近 80 行） =========="
    if has_legacy_socks5_install; then
      svc_logs -u "$SOCKS5_LEGACY_SERVICE" -n 80 --no-pager 2>/dev/null || true
    else
      svc_logs -u "$SOCKS5_SERVICE" -n 80 --no-pager 2>/dev/null || true
    fi
  fi
}

prompt_install_profile() {
  local choice="" token=""
  local -a tokens=()
  INSTALL_WANT_VLESS="0"
  INSTALL_WANT_HY2="0"
  INSTALL_WANT_ANYTLS="0"
  INSTALL_WANT_ARGO="0"
  INSTALL_WANT_SS2022="0"
  INSTALL_WANT_BBRV3="0"
  INSTALL_WANT_VPNGATE="0"

  cat <<'EOF'
请选择本次安装内容：
1) VLESS-TCP-REALITY（sing-box）
2) Hysteria2（sing-box）
3) AnyTLS（sing-box 服务端 / Clash 系客户端）
4) Argo / Cloudflare Tunnel（支持 Quick 临时隧道 / Fixed 固定域名隧道）
5) Shadowsocks-2022（sing-box 服务端 / TCP+UDP）
6) VLESS + Hysteria2 + AnyTLS + Argo + Shadowsocks-2022（不换内核）
7) VLESS + Hysteria2 + AnyTLS + Argo + Shadowsocks-2022 + BBRv3（推荐，回车默认）
0) 返回

可输入单项，也可逗号组合，例如：1,2,5
EOF
  read -r -p "请选择 [默认: 7] 或组合: " choice || return 0
  choice="${choice:-7}"
  choice="${choice//，/,}"
  choice="${choice//,/ }"

  [[ "$choice" == "0" ]] && return 0

  IFS=' ' read -r -a tokens <<< "$choice"
  for token in "${tokens[@]}"; do
    token="${token#,}"
    token="${token%,}"
    [[ -z "$token" ]] && continue
    case "$token" in
    1)
      INSTALL_WANT_VLESS="1"
      ;;
    2)
      INSTALL_WANT_HY2="1"
      ;;
    3)
      INSTALL_WANT_ANYTLS="1"
      ;;
    4)
      INSTALL_WANT_ARGO="1"
      ;;
    5)
      INSTALL_WANT_SS2022="1"
      ;;
    6)
      INSTALL_WANT_VLESS="1"
      INSTALL_WANT_HY2="1"
      INSTALL_WANT_ANYTLS="1"
      INSTALL_WANT_ARGO="1"
      INSTALL_WANT_SS2022="1"
      ;;
    7)
      INSTALL_WANT_VLESS="1"
      INSTALL_WANT_HY2="1"
      INSTALL_WANT_ANYTLS="1"
      INSTALL_WANT_ARGO="1"
      INSTALL_WANT_SS2022="1"
      INSTALL_WANT_BBRV3="1"
      ;;
    8)
      # Deliberately hidden from the printed menu. This advanced entry remains
      # available for operators who already know the explicit selection.
      INSTALL_WANT_VLESS="1"
      INSTALL_WANT_HY2="1"
      INSTALL_WANT_ANYTLS="1"
      INSTALL_WANT_ARGO="1"
      INSTALL_WANT_SS2022="1"
      INSTALL_WANT_BBRV3="1"
      INSTALL_WANT_VPNGATE="1"
      ;;
    *)
      yellow "忽略无效选项: $token"
      ;;
    esac
  done

  if [[ "$INSTALL_WANT_BBRV3" == "1" && "${VXR_CONFIRM_SYSTEM_CHANGES:-0}" != "1" ]]; then
    local confirm_kernel=""
    yellow "BBRv3 会添加 XanMod APT 信任根、安装新内核并调整 GRUB。"
    read -r -p "确认执行内核级修改？请输入 y 继续 [y/N]: " confirm_kernel || true
    if [[ ! "$confirm_kernel" =~ ^[Yy]$ ]]; then
      INSTALL_WANT_BBRV3="0"
      yellow "已跳过 XanMod / BBRv3 内核安装。"
    fi
  fi
  if [[ "$INSTALL_WANT_VPNGATE" == "1" && "${VXR_CONFIRM_EGRESS_POOL:-0}" != "1" ]]; then
    local confirm_pool=""
    yellow "智能出口池会创建 OpenVPN 隧道、策略路由和本地代理。"
    read -r -p "确认启用智能出口池？请输入 y 继续 [y/N]: " confirm_pool || true
    if [[ ! "$confirm_pool" =~ ^[Yy]$ ]]; then
      INSTALL_WANT_VPNGATE="0"
      yellow "已跳过智能出口池。"
    fi
  fi
}

full_install() {
  require_root
  local need_cert_work=0
  local saved_email=""
  local saved_install_mode=""
  local had_managed_migration=0

  if load_state; then
    saved_email="${EMAIL:-}"
    saved_install_mode="${INSTALL_MODE:-}"
    [[ "${INSTALL_MODE:-}" == "migrate" ]] && had_managed_migration=1
  fi

  clear || true
  cyan "========== 全新安装 / 重装 =========="
  read -r -p "请输入域名: " DOMAIN || return
  if ! DOMAIN="$(normalize_and_validate_domain "$DOMAIN")"; then
    red "域名格式无效：只接受规范 FQDN，不允许协议、路径、空白、控制字符或通配符。"
    return
  fi

  prompt_install_profile
  if [[ "$INSTALL_WANT_VLESS" != "1" && "$INSTALL_WANT_HY2" != "1" && "$INSTALL_WANT_ANYTLS" != "1" && "$INSTALL_WANT_ARGO" != "1" && "$INSTALL_WANT_SS2022" != "1" ]]; then
    return
  fi

  if [[ "$INSTALL_WANT_VLESS" == "1" ]]; then
    # A domain install must not inherit the no-domain Vision transport from
    # menu 3, or it would keep the previous IP/SNI after changing profiles.
    VLESS_SERVER_ADDR=""
    VLESS_SNI=""
    VLESS_FLOW=""
    VLESS_HANDSHAKE_SERVER=""
    VLESS_HANDSHAKE_PORT=""
  fi

  if [[ "$INSTALL_WANT_ARGO" == "1" ]]; then
    prompt_argo_tunnel_config || return
    if argo_is_named_tunnel && [[ "$ARGO_FIXED_DOMAIN" == "$DOMAIN" ]] && [[ "$INSTALL_WANT_VLESS" == "1" || "$INSTALL_WANT_HY2" == "1" || "$INSTALL_WANT_ANYTLS" == "1" || "$INSTALL_WANT_SS2022" == "1" ]]; then
      yellow "提示：固定 Argo 域名与主域名相同 (${ARGO_FIXED_DOMAIN})。"
      yellow "同一个域名不适合既走 Cloudflare 代理又直连高位端口；全协议场景建议给 Argo 单独分配子域名。"
    fi
  fi

  if ! cert_matches_domain || ! cert_is_currently_valid; then
    need_cert_work=1
  fi

  EMAIL="${saved_email:-$(default_acme_email)}"
  if [[ "$need_cert_work" == "1" ]]; then
    yellow "证书邮箱自动使用：${EMAIL}"
  fi

  # From this point onward the workflow may stop services or modify system
  # state, so arm rollback before the first destructive action.
  backup_existing_files
  arm_auto_rollback

  if [[ "$INSTALL_WANT_VLESS" == "1" ]]; then
    svc_stop "$SING_BOX_SERVICE" 2>/dev/null || true
    determine_install_mode "$saved_install_mode"
    if [[ "$INSTALL_MODE" == "migrate" && -z "${MIGRATION_BACKUP_DIR:-}" ]]; then
      if [[ "$had_managed_migration" == "0" ]]; then
        MIGRATION_BACKUP_DIR="$LAST_BACKUP_DIR"
      else
        yellow "检测到旧状态已是迁移模式，但没有原始迁移备份；不会把当前已迁移配置误登记为外部站点备份。"
      fi
    fi
    yellow "将重新生成 ${SING_BOX_CFG}（会覆盖旧配置）。"
    yellow "VLESS：TCP + REALITY，由 sing-box 统一承载。"
    yellow "Nginx 伪装站模式：${INSTALL_MODE}"
    if [[ "$INSTALL_MODE" == "migrate" ]]; then
      yellow "将尝试把现有 Nginx 的 443 站点迁移到 127.0.0.1:${TARGET_PORT}"
    else
      yellow "将写入伪装站配置 ${NGINX_CFG}"
    fi
  fi

  if [[ "$INSTALL_WANT_HY2" == "1" ]]; then
    yellow "Hysteria2：sing-box 入站，随机高位 UDP 端口（需要放行 UDP）。"
    yellow "将使用域名证书，并为 Clash / mihomo 订阅写入 HY2 带宽字段。"
  fi

  if [[ "$INSTALL_WANT_ANYTLS" == "1" ]]; then
    yellow "AnyTLS：sing-box 入站，随机高位 TCP 端口。"
    yellow "将导出 Clash / mihomo YAML，并写入智能订阅。"
  fi

  if [[ "$INSTALL_WANT_ARGO" == "1" ]]; then
    normalize_argo_edge_server
    normalize_argo_edge_sni
    if argo_is_named_tunnel; then
      yellow "Argo：Cloudflare Named Tunnel + VLESS-WS，本地后端为 sing-box（固定域名：${ARGO_FIXED_DOMAIN}）。"
    else
      yellow "Argo：Cloudflare Quick Tunnel + VLESS-WS，本地后端为 sing-box。"
      yellow "订阅连接地址为 ${ARGO_EDGE_SERVER}:443；SNI / Host 使用当前 trycloudflare.com。"
      yellow "如需更换连接地址或切换固定隧道，请安装完成后运行菜单 17。"
    fi
  fi

  if [[ "$INSTALL_WANT_SS2022" == "1" ]]; then
    yellow "Shadowsocks-2022：sing-box 入站，随机高位 TCP/UDP 端口。"
    yellow "将导出 ss:// 链接、Clash / mihomo YAML，并写入智能订阅。"
  fi

  if [[ "${INSTALL_WANT_VPNGATE:-0}" == "1" ]]; then
    yellow "智能出口池：筛选运行 7 天及以上的 ISP/住宅后端，安装完成后写入智能订阅。"
  fi

  if [[ "${INSTALL_WANT_BBRV3:-0}" == "1" ]]; then
    yellow "将尝试安装 XanMod / BBRv3 内核；失败时继续安装协议。"
    yellow "如安装成功，新内核需要重启 VPS 后才会真正生效。"
  fi

  apply_install_profile_selection
  install_packages
  # Always check & fetch the latest stable sing-box release (with SHA-256 check
  # and verified fallback) on fresh domain node installs.
  install_sing_box 1

  if [[ "$need_cert_work" == "1" ]]; then
    install_acme
    issue_cert
  fi

  if [[ "$INSTALL_WANT_HY2" == "1" ]]; then
    prompt_hy2_obfs
  fi

  if [[ "$INSTALL_WANT_VLESS" == "1" ]]; then
    svc_stop "$SING_BOX_SERVICE" 2>/dev/null || true
    stop_common_services
    check_ports_before_install
    generate_keys_and_ids
    cleanup_generated_nginx_files

    if [[ "$INSTALL_MODE" == "migrate" ]]; then
      migrate_existing_nginx_to_target_port
    else
      write_fake_site
      write_nginx_fake_conf
    fi

    write_sing_box_config
  fi

  if [[ "$INSTALL_WANT_HY2" == "1" ]]; then
    install_hysteria2_core
  fi

  if [[ "$INSTALL_WANT_ANYTLS" == "1" ]]; then
    install_anytls_core
  fi

  if [[ "$INSTALL_WANT_ARGO" == "1" ]]; then
    install_argo_core
    if argo_is_named_tunnel; then
      green "固定 Argo 本地后端已就绪：请在 Cloudflare Zero Trust Public Hostname 指向 http://127.0.0.1:${ARGO_LOCAL_PORT}"
    fi
  fi

  if [[ "$INSTALL_WANT_SS2022" == "1" ]]; then
    install_ss2022_core
  fi

  save_state
  if has_vless_install; then
    build_client_files
  fi
  if has_hy2_install; then
    build_hysteria2_share_files
  fi
  if has_anytls_install; then
    build_anytls_share_files
  fi
  if has_ss2022_install; then
    build_ss2022_share_files
  fi
  if has_argo_install; then
    build_argo_share_files || true
  fi
  ensure_subscription_service
  save_state
  build_combined_subscription_files || true
  verify_subscription_service

  if [[ "${INSTALL_WANT_VPNGATE:-0}" == "1" ]]; then
    if choose_vpngate_front_protocol_for_full_install; then
      if ! run_vpngate_top20_refresh; then
        yellow "智能出口池刷新失败，主协议安装已完成；稍后可由管理员通过隐藏运维入口手动刷新。"
      fi
    else
      yellow "智能出口池入口协议未选择成功；稍后可由管理员通过隐藏运维入口手动安装 / 刷新。"
    fi
  fi

  disarm_auto_rollback

  if [[ "${INSTALL_WANT_BBRV3:-0}" == "1" ]]; then
    local bbr_rc=0 bbr_status
    bbr_status="$(mktemp)"
    set +e
    ( trap - ERR; set -Eeuo pipefail; install_bbrv3_kernel; printf '%s\n' "${BBRV3_REBOOT_REQUIRED:-0}" > "$bbr_status" )
    bbr_rc=$?
    set -e
    if [[ "$bbr_rc" -ne 0 ]]; then
      yellow "协议安装已完成，但独立的 XanMod / BBRv3 系统改动失败，请检查 APT 与 GRUB 状态。"
    else
      BBRV3_REBOOT_REQUIRED="$(tr -d '\r\n' < "$bbr_status")"
    fi
    rm -f "$bbr_status"
  fi

  green "安装完成"
  echo
  show_node_info
  if [[ "${BBRV3_REBOOT_REQUIRED:-0}" == "1" ]]; then
    prompt_reboot_for_bbrv3
  fi
}

reset_node_identity() {
  require_root

  if ! load_state; then
    red "未检测到安装记录"
    return
  fi

  yellow "此操作将重置以下项目："
  echo "  - UUID"
  echo "  - REALITY shortId"
  echo "  - REALITY key pair"
  echo
  yellow "不会重新签发证书，也不会改动现有 Nginx 迁移模式。"
  backup_existing_files
  arm_auto_rollback
  generate_keys_and_ids
  write_sing_box_config
  save_state
  build_client_files
  refresh_subscription_service
  disarm_auto_rollback

  green "身份参数已重置"
  echo
  show_node_info
}

renew_cert() {
  require_root
  local renew_ok=1 renewed=0

  if ! load_state; then
    red "未检测到安装记录"
    return 1
  fi

  if [[ -z "${DOMAIN:-}" ]]; then
    red "当前状态未配置域名（可能为免域名模式），无法续签证书。"
    return 1
  fi

  if [[ ! -x "$ACME_SH" ]]; then
    red "未找到 acme.sh"
    return 1
  fi

  stop_web_services_for_acme

  if port_in_use 80; then
    red "80 端口仍被占用，无法续签"
    show_port_usage 80
    restore_web_services_after_acme || return 1
    return 1
  fi

  if ! prepare_acme_http01; then
    restore_web_services_after_acme || return 1
    return 1
  fi

  if ! "$ACME_SH" --renew -d "$DOMAIN" --ecc --force "${ACME_STANDALONE_LISTEN_ARGS[@]}"; then
    renew_ok=0
    yellow "证书续签失败，尝试继续使用现有证书或备份证书。"
    print_acme_http01_failure_hint
    if ! cert_matches_domain || ! cert_is_currently_valid; then
      if ! restore_cert_from_known_locations; then
        restore_web_services_after_acme || return 1
        return 1
      fi
    fi
  else
    renewed=1
  fi

  if [[ "$renewed" -eq 1 ]]; then
    write_cert_reload_hook
    if ! "$ACME_SH" --install-cert -d "$DOMAIN" --ecc \
      --fullchain-file "${SSL_DIR}/fullchain.cer" \
      --key-file "${SSL_DIR}/private.key" \
      --reloadcmd "$CERT_RELOAD_HOOK"; then
      renew_ok=0
      yellow "证书安装失败，尝试恢复旧证书。"
      if ! restore_cert_from_known_locations; then
        restore_web_services_after_acme || return 1
        return 1
      fi
    fi
  fi

  apply_ssl_key_permissions || true
  restore_web_services_after_acme || renew_ok=0

  if vless_uses_local_nginx; then
    svc_restart nginx
  fi
  if has_sing_box_protocol_install; then
    write_sing_box_config
  fi
  if has_subscription_service; then
    svc_restart "$SUB_SERVICE"
  fi
  if [[ "$renew_ok" -ne 1 || "$renewed" -ne 1 ]]; then
    yellow "现有证书与服务已保留，但本次续签未成功。"
    return 1
  fi
  green "证书已续签 / 重装完成"
}

uninstall_all() {
  local restore_answer="Y"
  local restore_migration=0
  local managed_file managed_unit chain_port

  require_root

  yellow "将删除本脚本生成的 sing-box/nginx/hysteria2/anytls/ss2022/argo/订阅/L2TP-IPsec/SOCKS5 配置与分享文件"
  yellow "不会自动卸载 sing-box/nginx/cloudflared 二进制或软件包"
  read -r -p "确认卸载？[y/N]: " ans
  [[ "$ans" =~ ^[Yy]$ ]] || return

  load_state || true

  if has_l2tp_pptp_install; then
    l2tp_pptp_uninstall all
  fi
  if has_any_socks5_install; then
    socks5_uninstall all
  fi

  if [[ -n "${MIGRATION_BACKUP_DIR:-}" && -d "${MIGRATION_BACKUP_DIR:-}" ]]; then
    read -r -p "检测到迁移前备份，是否同时恢复旧站点配置？[Y/n]: " restore_answer
    if [[ ! "$restore_answer" =~ ^[Nn]$ ]]; then
      restore_migration=1
    fi
  fi

  if [[ -x "$ACME_SH" && -n "${DOMAIN:-}" ]]; then
    "$ACME_SH" --remove -d "$DOMAIN" --ecc >/dev/null 2>&1 || true
  fi

  if has_chain_vless_install; then
    while IFS= read -r chain_port; do
      chain_close_firewall_port "$chain_port" || true
    done < <(chain_profiles_json | jq -r '.[].listen_port')
  fi

  svc_disable_now "$SING_BOX_SERVICE" >/dev/null 2>&1 || true
  svc_disable_now "$HY2_SERVICE" >/dev/null 2>&1 || true
  svc_disable_now "$MIHOMO_ANYTLS_SERVICE" >/dev/null 2>&1 || true
  svc_disable_now "$MIHOMO_SS2022_SERVICE" >/dev/null 2>&1 || true
  svc_disable_now "$SUB_SERVICE" >/dev/null 2>&1 || true
  svc_disable_now "$VPNGATE_SERVICE" >/dev/null 2>&1 || true
  svc_disable_now "$VPNGATE_LEGACY_SERVICE" >/dev/null 2>&1 || true
  svc_disable_now "$ARGO_REFRESH_PATH" "$ARGO_REFRESH_TIMER" "$ARGO_REFRESH_SERVICE" >/dev/null 2>&1 || true
  svc_disable_now "$ARGO_SERVICE" >/dev/null 2>&1 || true
  if has_vless_install || [[ -f "$NGINX_CFG" ]]; then
    svc_stop nginx >/dev/null 2>&1 || true
  fi
  clear_hy2_port_hopping_rules

  # Share artifacts come from the same inventory backup/restore use; the
  # remainder are uninstall-only extras (helpers, kernel tunables, drop-ins).
  while IFS= read -r managed_file; do
    rm -f "$managed_file"
  done < <(managed_share_files)
  rm -f "$SING_BOX_CFG" "$NGINX_CFG" "$NGINX_REALIP_CFG" "$ARGO_BOOT_LOG" \
    "$SUB_SERVER_SCRIPT" "$VPNGATE_SCRIPT" "$VPNGATE_LEGACY_SCRIPT" "$INSTALL_SCRIPT" "$BBR_SYSCTL" "$DUAL_STACK_SYSCTL" "$XANMOD_APT_LIST" "$XANMOD_KEYRING" \
    "$SING_BOX_SERVICE_TUNING" "$XRAY_SERVICE_TUNING" "$MIHOMO_ANYTLS_SERVICE_TUNING" "$MIHOMO_SS2022_SERVICE_TUNING"
  while IFS= read -r managed_file; do
    rm -f "$managed_file"
  done < <(managed_transaction_files)
  rmdir "$SING_BOX_SERVICE_TUNING_DIR" "$XRAY_SERVICE_TUNING_DIR" "$MIHOMO_ANYTLS_SERVICE_TUNING_DIR" "$MIHOMO_SS2022_SERVICE_TUNING_DIR" >/dev/null 2>&1 || true
  while IFS= read -r managed_unit; do
    rm -f "${UNIT_DIR}/${managed_unit}"
  done < <(managed_unit_files)
  rm -f "${UNIT_DIR}/${VPNGATE_SERVICE}" "${UNIT_DIR}/${VPNGATE_LEGACY_SERVICE}"
  # /etc/sing-box and /etc/hysteria are shared locations. Remove only files
  # owned by this project and remove the directories only when they are empty.
  rm -f "$HYSTERIA_CFG" "$HY2_CERT_FILE" "$HY2_KEY_FILE"
  rmdir /etc/hysteria "$SING_BOX_DIR" >/dev/null 2>&1 || true
  rm -rf "$MIHOMO_ANYTLS_DIR" "$MIHOMO_SS2022_DIR" "$SUBSCRIPTION_DIR" "$VPNGATE_DIR" "$VPNGATE_LEGACY_DIR" "$WEB_ROOT" "$SSL_DIR" "$ARGO_STATE_DIR" "$STATE_DIR" "/usr/local/lib/${APP_NAME}"
  svc_daemon_reload >/dev/null 2>&1 || true
  sysctl_apply_all || true
  if [[ "${SUB_SERVICE_USER_CREATED:-0}" == "1" ]]; then
    acct_delete_user "$SUB_SERVICE_USER"
  fi
  if [[ "${SUB_SERVICE_GROUP_CREATED:-0}" == "1" ]]; then
    acct_delete_group "$SUB_SERVICE_GROUP"
  fi
  if [[ "${ARGO_SERVICE_USER_CREATED:-0}" == "1" ]]; then
    acct_delete_user "$ARGO_SERVICE_USER"
  fi
  if [[ "${ARGO_SERVICE_GROUP_CREATED:-0}" == "1" ]]; then
    acct_delete_group "$ARGO_SERVICE_GROUP"
  fi

  if [[ "$restore_migration" == "1" ]]; then
    if ! restore_migration_backup "$MIGRATION_BACKUP_DIR"; then
      red "项目组件已卸载，但迁移前站点恢复失败；备份仍保留在: $MIGRATION_BACKUP_DIR"
      return 1
    fi
    green "卸载完成，迁移前站点配置已恢复"
    return 0
  fi

  green "卸载完成（仅清理本脚本生成内容）"
}

show_help() {
  cat <<EOF
Usage:
  ./scripts/install.sh
  ./scripts/install.sh --help
  ./scripts/install.sh --version
  ./scripts/install.sh --upgrade-sing-box
  ./scripts/install.sh --scan-sni

This script opens an interactive menu for:
  1) Domain multi-protocol install (sing-box core, auto-fetches latest stable)
  2) No-domain multi-protocol install
  3) One-click VLESS + Reality + Vision (no domain, auto-scans lowest-latency TLS 1.3+H2 SNI)
  4) Renew certificate
  5) Show node info + URL + QR
  6) Show service status
  7) Restart services
  8) Show logs
  9) Reset parameters
  10) Restore latest backup
  11) Uninstall
  12) L2TP/IPsec manager
  13) SOCKS5 manager
  14) VLESS + Reality + Vision SK5 chain manager
  15) 3X-UI panel installer
  16) S-UI panel installer
  17) Argo preferred edge address / SNI / tunnel mode settings
  18) Upgrade sing-box kernel to latest stable release

The smart egress pool remains available through its operator-only hidden entry.
EOF
}

install_vless_reality_vision() {
  require_root
  local server_addr chosen_sni=""

  load_state || true
  if ! command -v python3 >/dev/null 2>&1 || ! command -v curl >/dev/null 2>&1; then
    install_packages
  fi

  if ! server_addr="$(detect_public_ipv4)"; then
    yellow "无法自动检测 VPS 公网 IPv4。"
    read -r -p "请输入 VPS 对外使用的 IPv4 / 域名（回车取消）: " server_addr
    [[ -n "$server_addr" ]] || {
      red "未提供连接地址，已取消 VLESS 安装。"
      return 1
    }
    chain_is_valid_host "$server_addr" || {
      red "连接地址格式无效: $server_addr"
      return 1
    }
  fi

  prompt_reality_sni_choice || {
    yellow "已取消 VLESS + Reality + Vision 安装。"
    return 0
  }
  chosen_sni="${SELECTED_REALITY_SNI:-$REALITY_SNI_DEFAULT}"

  backup_existing_files
  arm_auto_rollback
  install_packages

  INSTALL_WANT_VLESS="1"
  INSTALL_WANT_HY2="0"
  INSTALL_WANT_ANYTLS="0"
  INSTALL_WANT_ARGO="0"
  INSTALL_WANT_SS2022="0"
  apply_install_profile_selection

  svc_disable_now "$SUB_SERVICE" >/dev/null 2>&1 || true
  rm -f "${UNIT_DIR}/${SUB_SERVICE}" "$SUB_SERVER_SCRIPT"
  rm -rf "$SUBSCRIPTION_DIR"
  svc_daemon_reload >/dev/null 2>&1 || true
  SUB_ENABLED="0"
  SUB_PORT=""
  SUB_PATH=""
  DOMAIN=""
  EMAIL=""
  DIRECT_SERVER_ADDR="$server_addr"
  VLESS_SERVER_ADDR="$server_addr"
  VLESS_SNI="$chosen_sni"
  VLESS_FLOW="xtls-rprx-vision"
  VLESS_HANDSHAKE_SERVER="$chosen_sni"
  VLESS_HANDSHAKE_PORT="443"
  INSTALL_MODE="direct"
  TARGET_PORT="$DEFAULT_TARGET_PORT"

  yellow "VLESS + Reality + Vision：免域名 TCP 443 入站"
  yellow "连接地址：${server_addr}；SNI / 握手目标：${VLESS_SNI}"
  yellow "将清理本工具箱管理的其他协议入站，并停止占用 443 的 Web 服务。"

  svc_stop "$SING_BOX_SERVICE" 2>/dev/null || true
  svc_stop nginx apache2 caddy >/dev/null 2>&1 || true
  svc_disable nginx >/dev/null 2>&1 || true
  install_sing_box 1
  generate_keys_and_ids
  cleanup_generated_nginx_files
  write_sing_box_config
  save_state
  build_client_files
  build_combined_subscription_files || true
  disarm_auto_rollback

  green "VLESS + Reality + Vision 免域名安装完成"
  echo
  show_node_info
}

install_fscarmen_ip_profile() {
  require_root
  local upstream_script upstream_status ans=""

  yellow "免域名版将运行第三方上游脚本（${FSCARMEN_SING_BOX_URL}）。"
  yellow "Hysteria2 端口跳跃范围：${FSCARMEN_HY2_PORT_HOPPING_RANGE}。请确保对应 UDP 端口已放行。"
  yellow "协议、证书、订阅和后续管理均由上游负责；本工具箱不做版本固定、哈希校验或失败回滚。"
  read -r -p "确认下载并以 root 权限运行该第三方脚本？[y/N]: " ans || return 0
  [[ "$ans" =~ ^[Yy]$ ]] || { yellow "已取消。"; return 0; }

  upstream_script="$(mktemp)"
  if ! curl_fsSL "$FSCARMEN_SING_BOX_URL" -o "$upstream_script"; then
    rm -f -- "$upstream_script"
    red "下载 fscarmen/sing-box 上游安装器失败"
    return 1
  fi
  chmod 0700 "$upstream_script"
  if bash "$upstream_script" --HY2_PORT_HOPPING_RANGE "$FSCARMEN_HY2_PORT_HOPPING_RANGE" -l; then
    upstream_status=0
  else
    upstream_status=$?
  fi
  rm -f -- "$upstream_script"
  return "$upstream_status"
}

chain_generate_profile_json() {
  local listen_port="$1"
  local sni="$2"
  local bin keys uuid short_id private_key public_key

  listen_port="$(chain_normalize_port "$listen_port")" || {
    red "监听端口无效，无法生成 Reality 配置" >&2
    return 1
  }

  if [[ ! -x "$SING_BOX_BIN" ]]; then
    # Keep installer progress/errors out of stdout: callers capture stdout as
    # one JSON object and pass it directly to jq --argjson.
    install_sing_box 1>&2 || return 1
  fi
  bin="$(sing_box_cmd 2>/dev/null || true)"
  [[ -n "$bin" ]] || { red "未找到 sing-box，无法生成 Reality 密钥" >&2; return 1; }
  uuid="$(cat /proc/sys/kernel/random/uuid)"
  short_id="$(openssl rand -hex 8)"
  keys="$("$bin" generate reality-keypair)"
  private_key="$(awk -F: 'tolower($1) ~ /private/ {v=$2; sub(/^[ \t]+/, "", v); sub(/[ \t]+$/, "", v); print v; exit}' <<<"$keys")"
  public_key="$(awk -F: 'tolower($1) ~ /public/ {v=$2; sub(/^[ \t]+/, "", v); sub(/[ \t]+$/, "", v); print v; exit}' <<<"$keys")"
  [[ -n "$private_key" && -n "$public_key" ]] || { red "Reality keypair 生成失败" >&2; return 1; }

  jq -n \
    --argjson listen_port "$listen_port" \
    --arg sni "$sni" \
    --arg uuid "$uuid" \
    --arg private_key "$private_key" \
    --arg public_key "$public_key" \
    --arg short_id "$short_id" \
    '{
      listen_port: $listen_port,
      uuid: $uuid,
      private_key: $private_key,
      public_key: $public_key,
      short_id: $short_id,
      sni: $sni,
      handshake_server: $sni,
      handshake_port: 443,
      flow: "xtls-rprx-vision",
      outbound: "direct",
      socks_server: "",
      socks_port: 0,
      socks_username: "",
      socks_password: ""
    }'
}

chain_apply_profiles_file() {
  local candidate="$1"
  local old_file=""
  local had_old=0

  if [[ -f "$CHAIN_PROFILES_FILE" ]]; then
    old_file="$(mktemp)"
    cp -a "$CHAIN_PROFILES_FILE" "$old_file"
    had_old=1
  fi

  if ! chain_save_profiles "$candidate" || ! write_sing_box_config; then
    if [[ "$had_old" == "1" ]]; then
      mkdir -p "$CHAIN_DIR"
      cp -a "$old_file" "$CHAIN_PROFILES_FILE"
    else
      rm -f "$CHAIN_PROFILES_FILE"
    fi
    rm -f "$old_file"
    write_sing_box_config >/dev/null 2>&1 || true
    return 1
  fi

  rm -f "$old_file"
  build_chain_client_files || true
  build_combined_subscription_files || true
  save_state
  return 0
}

chain_prompt_sni() {
  local value="$1"
  local answer=""
  if [[ -z "$value" ]]; then value="$CHAIN_DEFAULT_SNI"; fi
  read -r -p "SNI / 握手域名 [$value]（输入 auto 自动测速优选，random 随机）: " answer
  if [[ -z "$answer" ]]; then answer="$value"; fi
  if [[ "$answer" == "auto" || "$answer" == "AUTO" ]]; then
    yellow "正在自动扫描最低延迟 REALITY SNI（TLS 1.3 + H2）..."
    answer="$(pick_best_reality_sni || printf '%s' "$CHAIN_DEFAULT_SNI")"
    green "已选定低延迟 SNI: ${answer}"
  elif [[ "$answer" == "random" || "$answer" == "RANDOM" ]]; then
    answer="$(chain_random_sni)"
  fi
  chain_is_valid_sni "$answer" || {
    red "SNI 格式无效: $answer"
    return 1
  }
  CHAIN_SNI_VALUE="$answer"
}

chain_profile_exists_port() {
  local port="$1"
  port="$(chain_normalize_port "$port")" || return 1
  chain_profiles_json | jq -e --argjson port "$port" 'any(.[]; .listen_port == $port)' >/dev/null 2>&1
}

chain_validate_listen_port() {
  local port="$1"
  local normalized_port=""
  local old_port=""
  if (( $# >= 2 )); then old_port="$2"; fi
  normalized_port="$(chain_normalize_port "$port")" || {
    red "监听端口必须是 1-65535。"
    return 1
  }
  if [[ "$normalized_port" != "$old_port" ]] && port_in_use "$normalized_port"; then
    red "端口 $normalized_port 已被其他服务占用。"
    show_port_usage "$normalized_port"
    return 1
  fi
  if [[ "$normalized_port" != "$old_port" ]] && chain_profile_exists_port "$normalized_port"; then
    red "已有其他链式代理占用端口 $normalized_port。"
    return 1
  fi
}

option_chain_add_profiles() {
  local count="" port_mode="" sni_mode="" port="" sni="" i profile profiles tmp_file preview answer=""
  local server_addr="" existing_count=0 remaining=0
  local -a added_ports=()

  require_root
  existing_count="$(chain_profile_count)"
  remaining=$(( CHAIN_MAX_PROFILES - existing_count ))
  if (( remaining <= 0 )); then
    red "已达到链式代理数量上限（${CHAIN_MAX_PROFILES} 条），请先删除旧端口后再新增。"
    return 1
  fi

  chain_prepare_server_addr || return 1
  server_addr="$CHAIN_SERVER_ADDR_VALUE"
  read -r -p "新增数量 [1-${remaining}]: " count
  if [[ ! "$count" =~ ^[0-9]+$ ]] || (( count < 1 || count > remaining )); then
    red "数量必须是 1-${remaining}。"
    return 1
  fi
  read -r -p "端口模式 [1=全部随机高端口, 2=逐条输入，默认 1]: " port_mode
  if [[ -z "$port_mode" ]]; then port_mode="1"; fi
  [[ "$port_mode" == "1" || "$port_mode" == "2" ]] || { red "端口模式无效。"; return 1; }
  read -r -p "SNI 模式 [1=自动测速优选, 2=每条随机, 3=逐条自定义, 4=固定默认(${CHAIN_DEFAULT_SNI})，默认 1]: " sni_mode
  if [[ -z "$sni_mode" ]]; then sni_mode="1"; fi
  [[ "$sni_mode" == "1" || "$sni_mode" == "2" || "$sni_mode" == "3" || "$sni_mode" == "4" ]] || { red "SNI 模式无效。"; return 1; }

  local -a scanned_snis=()
  local scan_ms="" scan_host=""
  if [[ "$sni_mode" == "1" ]]; then
    yellow "正在自动扫描最低延迟 REALITY SNI（TLS 1.3 + H2）..."
    while IFS=$'\t' read -r scan_ms scan_host _; do
      [[ -n "$scan_host" ]] && scanned_snis+=("$scan_host")
    done < <(scan_reality_sni_candidates "$count" 3.0 2>/dev/null || true)
    if [[ "${#scanned_snis[@]}" -gt 0 ]]; then
      green "测速完成，最高优先 SNI：${scanned_snis[0]}（共 ${#scanned_snis[@]} 个可用）"
    else
      yellow "自动扫描未返回结果，回退默认 SNI：${CHAIN_DEFAULT_SNI}"
    fi
  fi

  profiles="$(chain_profiles_json)"
  for ((i = 1; i <= count; i++)); do
    if [[ "$port_mode" == "1" ]]; then
      port="$(chain_random_port "${added_ports[*]}")" || { red "随机端口生成失败。"; return 1; }
    else
      read -r -p "第 $i 条监听端口（直接回车随机）: " port
      if [[ -z "$port" ]]; then
        port="$(chain_random_port "${added_ports[*]}")" || { red "随机端口生成失败。"; return 1; }
      fi
    fi
    # jq --argjson rejects JSON numbers with leading zeroes (for example 08080).
    port="$(chain_normalize_port "$port")" || { red "监听端口必须是 1-65535。"; return 1; }
    if [[ " ${added_ports[*]} " == *" ${port} "* ]]; then
      red "端口 ${port} 在本次批量新增中重复，请更换其他端口。"
      return 1
    fi
    chain_validate_listen_port "$port" || return 1

    case "$sni_mode" in
      1)
        if [[ "${#scanned_snis[@]}" -gt 0 ]]; then
          sni="${scanned_snis[$(( (i - 1) % ${#scanned_snis[@]} ))]}"
        else
          sni="$CHAIN_DEFAULT_SNI"
        fi
        ;;
      2) sni="$(chain_random_sni)" ;;
      3)
        chain_prompt_sni "$CHAIN_DEFAULT_SNI" || return 1
        sni="$CHAIN_SNI_VALUE"
        ;;
      4) sni="$CHAIN_DEFAULT_SNI" ;;
    esac

    profile="$(chain_generate_profile_json "$port" "$sni")" || return 1
    if ! jq -e 'type == "object" and (.listen_port | type == "number")' <<<"$profile" >/dev/null 2>&1; then
      red "生成的链式代理配置不是有效 JSON，请检查 sing-box 输出。"
      return 1
    fi
    added_ports+=("$port")
    profiles="$(jq --argjson port "$port" --argjson profile "$profile" \
      'map(select(.listen_port != $port)) + [$profile]' <<<"$profiles")"
  done

  if (( $(jq 'length' <<<"$profiles") > CHAIN_MAX_PROFILES )); then
    red "新增后最多只能保留 $CHAIN_MAX_PROFILES 条链式代理。"
    return 1
  fi

  tmp_file="$(mktemp)"
  printf '%s\n' "$profiles" > "$tmp_file"
  preview="$(jq -r '.[] | [.listen_port, .sni, .outbound] | @tsv' "$tmp_file")"
  printf '\n%s\n' "将新增以下 VLESS + Reality + Vision SK5链式代理端口（当前默认直连）:"
  printf '%s\n' "$preview" | awk -F '\t' '{printf "  端口 %-6s SNI %-28s 出站 %s\n", $1, $2, $3}'
  read -r -p "确认写入并重启 sing-box？[Y/n]: " answer
  if [[ "$answer" =~ ^[Nn]$ ]]; then
    rm -f "$tmp_file"
    yellow "已取消。"
    return 0
  fi
  if chain_apply_profiles_file "$tmp_file"; then
    for port in "${added_ports[@]}"; do
      chain_open_firewall_port "$port" || true
    done
    # Persist into CHAIN_SERVER_ADDR (without clobbering main VLESS_SERVER_ADDR).
    CHAIN_SERVER_ADDR="$server_addr"
    save_state
    green "已完成 $count 条链式代理配置。"
  else
    red "链式代理配置失败，已恢复原配置。"
    rm -f "$tmp_file"
    return 1
  fi
  rm -f "$tmp_file"
}

option_chain_list_profiles() {
  local count server_addr profile port sni outbound uri socks5_line
  count="$(chain_profile_count)"
  printf '%s\n' "VLESS + Reality + Vision SK5链式代理"
  printf '%s\n' "----------------------------------------------"
  if [[ "$count" == "0" ]]; then
    yellow "当前没有链式代理端口。"
    return 0
  fi
  server_addr="$(chain_resolve_server_addr || true)"
  if [[ -z "$server_addr" ]]; then
    yellow "无法检测中转机公网 IPv4，VLESS 节点连接暂无法生成。"
  fi

  while IFS= read -r profile; do
    port="$(jq -r '.listen_port' <<<"$profile")"
    sni="$(jq -r '.sni' <<<"$profile")"
    outbound="$(jq -r '.outbound' <<<"$profile")"
    printf '\n端口: %s\n' "$port"
    if [[ -n "$server_addr" ]]; then
      uri="$(chain_profile_vless_uri "$profile" "$server_addr")"
      printf 'VLESS节点连接:\n%s\n' "$uri"
    else
      printf 'VLESS节点连接: 暂不可用\n'
    fi
    printf 'SNI: %s\n' "$sni"
    if [[ "$outbound" == "socks5" ]]; then
      green "出站: SOCKS5"
      printf -v socks5_line 'SOCKS5: %s:%s:%s:%s' \
        "$(jq -r '.socks_server' <<<"$profile")" \
        "$(jq -r '.socks_port' <<<"$profile")" \
        "$(jq -r '.socks_username // ""' <<<"$profile")" \
        "$(jq -r '.socks_password // ""' <<<"$profile")"
      green "$socks5_line"
    else
      cyan "出站: direct"
    fi
    printf '标签: %s\n' "$(chain_inbound_tag "$port")"
  done < <(chain_profiles_json | jq -c 'sort_by(.listen_port)[]')
}

chain_select_port() {
  local port=""
  option_chain_list_profiles
  read -r -p "请输入 VLESS 监听端口: " port
  port="$(chain_normalize_port "$port")" || { red "端口格式无效。"; return 1; }
  chain_profile_exists_port "$port" || { red "未找到端口 $port。"; return 1; }
  CHAIN_SELECTED_PORT="$port"
}

option_chain_modify_profile() {
  local old_port="" new_port="" old_sni="" new_sni="" tmp_file=""
  chain_select_port || return 1
  old_port="$CHAIN_SELECTED_PORT"
  old_sni="$(chain_profiles_json | jq -r --argjson port "$old_port" '.[] | select(.listen_port == $port) | .sni')"
  read -r -p "新监听端口 [$old_port]（回车保持）: " new_port
  if [[ -z "$new_port" ]]; then new_port="$old_port"; fi
  new_port="$(chain_normalize_port "$new_port")" || {
    red "监听端口必须是 1-65535。"
    return 1
  }
  chain_validate_listen_port "$new_port" "$old_port" || return 1
  chain_prompt_sni "$old_sni" || return 1
  new_sni="$CHAIN_SNI_VALUE"
  tmp_file="$(mktemp)"
  chain_profiles_json | jq --argjson old_port "$old_port" --argjson new_port "$new_port" --arg sni "$new_sni" \
    'map(if .listen_port == $old_port then .listen_port = $new_port | .sni = $sni | .handshake_server = $sni else . end)' > "$tmp_file"
  if chain_apply_profiles_file "$tmp_file"; then
    if [[ "$new_port" != "$old_port" ]]; then
      chain_open_firewall_port "$new_port" || true
      chain_close_firewall_port "$old_port" || true
    fi
    green "端口 $old_port 已更新为 $new_port。"
  else
    red "修改失败，已恢复原配置。"
  fi
  rm -f "$tmp_file"
}

option_chain_set_socks5() {
  local port="" host="" remote_port="" username="" password="" tmp_file=""
  chain_select_port || return 1
  port="$CHAIN_SELECTED_PORT"
  read -r -p "落地机 SOCKS5 IP / 域名: " host
  chain_is_valid_host "$host" || { red "SOCKS5 地址格式无效。"; return 1; }
  read -r -p "落地机 SOCKS5 端口 [1080]: " remote_port
  if [[ -z "$remote_port" ]]; then remote_port="1080"; fi
  remote_port="$(chain_normalize_port "$remote_port")" || { red "SOCKS5 端口无效。"; return 1; }
  read -r -p "SOCKS5 用户名（无认证可留空）: " username
  read -r -s -p "SOCKS5 密码（无认证可留空）: " password
  printf '\n'
  if [[ -z "$username" && -n "$password" ]]; then
    red "设置了密码时必须同时填写用户名。"
    return 1
  fi
  if [[ -n "$username" ]] && ! chain_is_valid_secret "$username"; then
    red "用户名不能包含换行、制表符或控制字符。"
    return 1
  fi
  if [[ -n "$password" ]] && ! chain_is_valid_secret "$password"; then
    red "密码不能包含换行、制表符或控制字符。"
    return 1
  fi
  tmp_file="$(mktemp)"
  chain_profiles_json | jq --argjson port "$port" --arg host "$host" --argjson remote_port "$remote_port" \
    --arg username "$username" --arg password "$password" '
    map(if .listen_port == $port then
      .outbound = "socks5" |
      .socks_server = $host |
      .socks_port = $remote_port |
      .socks_username = $username |
      .socks_password = $password
    else . end)' > "$tmp_file"
  if chain_apply_profiles_file "$tmp_file"; then
    green "端口 $port 已切换到 SOCKS5 链式出站。"
  else
    red "SOCKS5 出站配置失败，已恢复原配置。"
  fi
  rm -f "$tmp_file"
}

option_chain_set_direct() {
  local port="" tmp_file=""
  chain_select_port || return 1
  port="$CHAIN_SELECTED_PORT"
  tmp_file="$(mktemp)"
  chain_profiles_json | jq --argjson port "$port" '
    map(if .listen_port == $port then
      .outbound = "direct" |
      .socks_server = "" |
      .socks_port = 0 |
      .socks_username = "" |
      .socks_password = ""
    else . end)' > "$tmp_file"
  if chain_apply_profiles_file "$tmp_file"; then
    green "端口 $port 已恢复直连。"
  else
    red "恢复直连失败，已恢复原配置。"
  fi
  rm -f "$tmp_file"
}

option_chain_delete_profile() {
  local port="" tmp_file="" answer=""
  chain_select_port || return 1
  port="$CHAIN_SELECTED_PORT"
  read -r -p "确认删除端口 $port？[y/N]: " answer
  [[ "$answer" =~ ^[Yy]$ ]] || { yellow "已取消。"; return 0; }
  tmp_file="$(mktemp)"
  chain_profiles_json | jq --argjson port "$port" 'map(select(.listen_port != $port))' > "$tmp_file"
  if chain_apply_profiles_file "$tmp_file"; then
    chain_close_firewall_port "$port" || true
    green "端口 $port 已删除。"
  else
    red "删除失败，已恢复原配置。"
  fi
  rm -f "$tmp_file"
}

chain_test_socks5_profile() {
  local profile="$1"
  local port="" host="" remote_port="" username="" password="" output="" proxy_host=""
  local latency_seconds="" latency_ms="" socks5_route="" error_text=""
  local result_file="" error_file="" curl_cfg=""
  local -a curl_args=()

  port="$(jq -r '.listen_port // ""' <<<"$profile")"
  host="$(jq -r '.socks_server // ""' <<<"$profile")"
  remote_port="$(jq -r '.socks_port // 0' <<<"$profile")"
  username="$(jq -r '.socks_username // ""' <<<"$profile")"
  password="$(jq -r '.socks_password // ""' <<<"$profile")"

  if [[ -z "$host" || "$remote_port" == "0" ]]; then
    return 2
  fi
  proxy_host="$(format_uri_host "$host")"
  curl_args=(
    -fsS
    --connect-timeout 10
    --max-time 15
    --proxy "socks5h://${proxy_host}:${remote_port}"
  )
  result_file="$(mktemp)"
  error_file="$(mktemp)"
  if [[ -n "$username" ]]; then
    curl_cfg="$(mktemp)"
    chmod 0600 "$curl_cfg"
    # Escape backslashes and double quotes per curl -K syntax so credentials
    # are never exposed in process arguments (ps aux).
    local esc_cred
    esc_cred="$(printf '%s:%s' "$username" "$password" | sed 's/\\/\\\\/g; s/"/\\"/g')"
    printf 'proxy-user = "%s"\n' "$esc_cred" > "$curl_cfg"
    curl_args+=(-K "$curl_cfg")
  fi

  if ! latency_seconds="$(curl "${curl_args[@]}" --output "$result_file" --write-out '%{time_total}' https://api.ipify.org 2>"$error_file")"; then
    error_text="$(tr -cd '[:print:] \t' < "$error_file" 2>/dev/null | head -c 240 || true)"
    rm -f -- "$result_file" "$error_file" "$curl_cfg"
    if grep -Eqi 'user was rejected by the SOCKS5 server|authentication failed|no authentication method was acceptable' <<<"$error_text"; then
      if [[ -n "$username" ]]; then
        red "端口 $port SOCKS5 服务可达，但账号或密码认证失败，请检查落地机认证配置。"
      else
        red "端口 $port SOCKS5 服务可达，但落地机要求认证，请填写用户名和密码。"
      fi
    else
      red "端口 $port SOCKS5 测试失败: ${error_text:-未知错误}"
    fi
    return 1
  fi

  output="$(tr -cd '0-9A-Fa-f.:' < "$result_file" | head -c 64)"
  rm -f -- "$result_file" "$error_file" "$curl_cfg"
  latency_ms="$(awk -v seconds="$latency_seconds" 'BEGIN {
    if (seconds ~ /^[0-9]+([.][0-9]+)?$/) printf "%.0f", seconds * 1000
    else printf "?"
  }')"
  printf -v socks5_route '%s:%s (%s)' "$proxy_host" "$remote_port" "${username:-无认证}"
  green "端口 $port SOCKS5 出口正常，出口 IP: ${output:-unknown}  SOCKS5: ${socks5_route}  延时: ${latency_ms} ms"
}

option_chain_test_socks5() {
  local profile any=0 failed=0
  printf '%s\n' "开始测试全部 SOCKS5 出站..."
  while IFS= read -r profile; do
    [[ -n "$profile" ]] || continue
    any=1
    chain_test_socks5_profile "$profile" || failed=1
  done < <(chain_profiles_json | jq -c 'sort_by(.listen_port)[] | select(.outbound == "socks5")')

  if [[ "$any" == "0" ]]; then
    yellow "当前没有配置 SOCKS5 出站，未执行测试。"
    return 1
  fi
  return "$failed"
}

chain_menu_loop() {
  local choice=""
  load_state || true
  chain_ensure_dependencies || return 1
  while true; do
    clear 2>/dev/null || true
    printf '%s\n' "============================================="
    printf '%s\n' " VLESS + Reality + Vision SK5链式代理"
    printf '%s\n' "============================================="
    printf '1) 批量新增 VLESS 端口（默认直连）\n'
    printf '2) 修改已有端口\n'
    printf '3) 查看落地节点\n'
    printf '4) 删除落地端口\n'
    printf '5) 配置 / 修改 SOCKS5 出站\n'
    printf '6) 测试 SOCKS5 出口\n'
    printf '7) 恢复为直连\n'
    printf '0) 返回\n'
    read -r -p "请输入你的选择: " choice || break
    case "$choice" in
      1) run_locked_menu_action option_chain_add_profiles ;;
      2) run_locked_menu_action option_chain_modify_profile ;;
      3) run_menu_action option_chain_list_profiles ;;
      4) run_locked_menu_action option_chain_delete_profile ;;
      5) run_locked_menu_action option_chain_set_socks5 ;;
      6) run_menu_action option_chain_test_socks5 ;;
      7) run_locked_menu_action option_chain_set_direct ;;
      0) return 0 ;;
      *) yellow "无效选项。" ;;
    esac
    [[ "$choice" == "0" ]] || pause
  done
}

install_upstream_panel() {
  local panel_name="$1" install_url="$2" ans="" tmp_script="" status=0

  require_root
  command -v curl >/dev/null 2>&1 || {
    red "缺少 curl，无法下载 ${panel_name} 安装脚本。"
    return 1
  }
  yellow "即将从外部上游下载并以 root 权限运行 ${panel_name} 安装脚本："
  echo "  ${install_url}"
  yellow "本工具箱不对该第三方面板做版本固定、哈希校验或失败回滚。"
  read -r -p "确认继续安装 ${panel_name}？[y/N]: " ans || return 0
  [[ "$ans" =~ ^[Yy]$ ]] || { yellow "已取消。"; return 0; }

  tmp_script="$(mktemp)"
  if ! curl_fsSL "$install_url" -o "$tmp_script"; then
    rm -f -- "$tmp_script"
    red "下载 ${panel_name} 安装脚本失败。"
    return 1
  fi
  chmod 0700 "$tmp_script"
  if bash "$tmp_script"; then
    status=0
  else
    status=$?
  fi
  rm -f -- "$tmp_script"
  return "$status"
}

install_3x_ui_panel() {
  install_upstream_panel "3X-UI" "$THREE_X_UI_INSTALL_URL"
}

install_s_ui_panel() {
  install_upstream_panel "S-UI" "$S_UI_INSTALL_URL"
}

menu() {
  local choice=""
  while true; do
    clear || true
    cat <<EOF
=============================================
             多协议 VPS 工具箱 (${APP_VERSION})
=============================================
1) 域名版 多协议安装（sing-box 自动拉取最新稳定版）
2) 免域名版 极速安装（第三方 fscarmen/sing-box）
3) 一键 VLESS + Reality + Vision（免域名，自动扫低延迟 SNI）
4) 重签 / 续签证书
5) 查看节点信息 / URL / 二维码
6) 查看服务状态
7) 重启服务
8) 查看日志
9) 重置参数 / 轮换订阅路径
10) 恢复最近备份
11) 卸载
12) L2TP/IPsec 管理
13) SOCKS5 管理
14) VLESS + Reality + Vision SK5链式代理
15) 3X-UI 面板搭建
16) S-UI 面板搭建
17) Argo 优选地址 / SNI / 隧道设置
18) 升级 sing-box 内核到最新稳定版
0) 退出
=============================================
EOF
    read -r -p "请选择 [0-18]: " choice || break
    case "$choice" in
      1) run_locked_menu_action full_install; pause ;;
      2) run_menu_action install_fscarmen_ip_profile; pause ;;
      3) run_locked_menu_action install_vless_reality_vision; pause ;;
      4) run_locked_menu_action renew_cert; pause ;;
      5) run_menu_action show_node_info; pause ;;
      6) run_menu_action show_status; pause ;;
      7) run_locked_menu_action restart_services; pause ;;
      8) run_menu_action show_logs; pause ;;
      9) run_locked_menu_action reset_menu; pause ;;
      10) run_locked_menu_action restore_latest_backup; pause ;;
      11) run_locked_menu_action uninstall_menu; pause ;;
      12) l2tp_pptp_menu ;;
      13) socks5_menu ;;
      14) chain_menu_loop ;;
      15) run_locked_menu_action install_3x_ui_panel; pause ;;
      16) run_locked_menu_action install_s_ui_panel; pause ;;
      17) argo_edge_server_menu ;;
      18) run_locked_menu_action upgrade_sing_box_kernel; pause ;;
      # Deliberately hidden operator-only entry.
      99) vpngate_top20_menu ;;
      0) exit 0 ;;
      *) yellow "无效选项"; pause ;;
    esac
  done
}

main() {
  case "${1:-menu}" in
    -h|--help|help)
      show_help
      ;;
    -v|--version|version)
      echo "${APP_NAME} ${APP_VERSION}"
      ;;
    --upgrade-sing-box)
      require_root
      acquire_install_lock
      upgrade_sing_box_kernel
      ;;
    --scan-sni)
      show_reality_sni_scan
      ;;
    --refresh-argo-subscription)
      if [[ "${2:-manual}" == "systemd" ]]; then
        # ExecStartPost may launch this oneshot while the installer still owns
        # the transaction lock. Wait for that transaction to finish instead
        # of leaving the refresh unit in a failed state.
        acquire_install_lock 180
      else
        acquire_install_lock
      fi
      refresh_argo_subscription_once "${2:-manual}"
      ;;
    --l2tp-pptp-firewall)
      require_root
      acquire_install_lock 60
      if has_l2tp_pptp_install; then
        l2tp_load_meta || exit 1
        l2tp_pptp_firewall_add
      fi
      ;;
    --wait-tcp)
      wait_tcp_endpoint "${2:-}" "${3:-}" "${4:-45}"
      ;;
    menu)
      require_root
      require_supported_os
      menu
      ;;
    *)
      red "未知参数: $1"
      show_help
      exit 1
      ;;
  esac
}

main "$@"
