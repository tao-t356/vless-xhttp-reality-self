#!/usr/bin/env bash
set -Eeuo pipefail

APP_NAME="vless-xhttp-reality-self"
APP_VERSION="0.19.9"
INSTALL_SCRIPT="/usr/local/bin/${APP_NAME}.sh"
INSTALL_SCRIPT_URL="https://raw.githubusercontent.com/tao-t356/vless-xhttp-reality-self/main/scripts/install.sh"

NODE_NAME_VLESS="vless+tcp-reality"
NODE_NAME_HY2="hy2"
NODE_NAME_ANYTLS="anytls"
NODE_NAME_ARGO="argo"
NODE_NAME_SS2022="ss2022"
ARGO_CLIENT_FINGERPRINT="chrome"
ARGO_EDGE_SERVER="www.visa.com"
ARGO_NAMED_DEFAULT_LOCAL_PORT="18080"

STATE_DIR="/etc/${APP_NAME}"
STATE_FILE="${STATE_DIR}/install.env"
ARGO_BOOT_LOG="${STATE_DIR}/argo.log"

SING_BOX_BIN="/usr/local/bin/sing-box"
SING_BOX_DIR="/etc/sing-box"
SING_BOX_CFG="${SING_BOX_DIR}/config.json"
SING_BOX_SERVICE="sing-box.service"

XRAY_CFG="/usr/local/etc/xray/config.json"

NGINX_CFG="/etc/nginx/conf.d/${APP_NAME}.conf"
NGINX_REALIP_CFG="/etc/nginx/conf.d/${APP_NAME}-realip.conf"

WEB_ROOT="/var/www/${APP_NAME}"
SSL_DIR="/etc/ssl/${APP_NAME}"

CLIENT_JSON="/root/${APP_NAME}-client.json"
SHARE_TXT="/root/${APP_NAME}-share.txt"
SUB_RAW_TXT="/root/${APP_NAME}-subscription-raw.txt"
SUB_B64_TXT="/root/${APP_NAME}-subscription-base64.txt"
NODE_QR_PNG="/root/${APP_NAME}-node-qr.png"
COMBO_SUB_RAW_TXT="/root/${APP_NAME}-all-subscription-raw.txt"
COMBO_SUB_B64_TXT="/root/${APP_NAME}-all-subscription-base64.txt"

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
HY2_URI_ALPN_COMPAT="h3,h2,http/1.1"
HY2_TLS_SNI=""
HY2_CERT_FILE="/etc/hysteria/cert.crt"
HY2_KEY_FILE="/etc/hysteria/private.key"
HY2_CLIENT_UP_MBPS="100"
HY2_CLIENT_DOWN_MBPS="1000"

MIHOMO_BIN="/usr/local/bin/mihomo"
MIHOMO_ANYTLS_DIR="/etc/mihomo-anytls"
MIHOMO_ANYTLS_CFG="${MIHOMO_ANYTLS_DIR}/config.yaml"
MIHOMO_ANYTLS_CERT="${MIHOMO_ANYTLS_DIR}/fullchain.cer"
MIHOMO_ANYTLS_KEY="${MIHOMO_ANYTLS_DIR}/private.key"
MIHOMO_ANYTLS_SERVICE="mihomo-anytls.service"
MIHOMO_GITHUB_API="https://api.github.com/repos/MetaCubeX/mihomo/releases/latest"
ANYTLS_CLIENT_YAML="/root/${APP_NAME}-anytls-clash-client.yaml"
ANYTLS_SHARE_TXT="/root/${APP_NAME}-anytls-share.txt"
ANYTLS_SUB_RAW_TXT="/root/${APP_NAME}-anytls-subscription-raw.txt"
ANYTLS_SUB_B64_TXT="/root/${APP_NAME}-anytls-subscription-base64.txt"
ANYTLS_QR_PNG="/root/${APP_NAME}-anytls-node-qr.png"

MIHOMO_SS2022_DIR="/etc/mihomo-ss2022"
MIHOMO_SS2022_CFG="${MIHOMO_SS2022_DIR}/config.yaml"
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
SUB_SHADOWROCKET_RAW_TXT="${SUBSCRIPTION_DIR}/shadowrocket-raw.txt"
SUB_SHADOWROCKET_B64_TXT="${SUBSCRIPTION_DIR}/shadowrocket-base64.txt"
SUB_CLASH_YAML="${SUBSCRIPTION_DIR}/clash.yaml"
SUB_CLASH_STABLE_YAML="${SUBSCRIPTION_DIR}/clash-stable.yaml"
SUB_INDEX_HTML="${SUBSCRIPTION_DIR}/index.html"
SUB_SERVER_SCRIPT="/usr/local/bin/${APP_NAME}-subscription-server.py"
SUB_SERVICE="${APP_NAME}-subscription.service"

CLOUDFLARED_BIN="/usr/local/bin/cloudflared"
CLOUDFLARED_GITHUB_API="https://api.github.com/repos/cloudflare/cloudflared/releases/latest"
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
XANMOD_BBRV3_PACKAGE="linux-xanmod-x64v3"
XANMOD_BBRV3_FALLBACK_PACKAGE="linux-xanmod-lts-x64v3"
XRAY_SERVICE_TUNING_DIR="/etc/systemd/system/xray.service.d"
XRAY_SERVICE_TUNING="${XRAY_SERVICE_TUNING_DIR}/10-${APP_NAME}-limits.conf"
SING_BOX_SERVICE_TUNING_DIR="/etc/systemd/system/${SING_BOX_SERVICE}.d"
SING_BOX_SERVICE_TUNING="${SING_BOX_SERVICE_TUNING_DIR}/10-${APP_NAME}-limits.conf"
MIHOMO_ANYTLS_SERVICE_TUNING_DIR="/etc/systemd/system/${MIHOMO_ANYTLS_SERVICE}.d"
MIHOMO_ANYTLS_SERVICE_TUNING="${MIHOMO_ANYTLS_SERVICE_TUNING_DIR}/10-${APP_NAME}-limits.conf"
MIHOMO_SS2022_SERVICE_TUNING_DIR="/etc/systemd/system/${MIHOMO_SS2022_SERVICE}.d"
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

DEFAULT_JSHOOK="123"

get_effective_jshook() {
  printf '%s' "${JSHOOK:-${DEFAULT_JSHOOK}}"
}

curl_fsSL() {
  local url="$1"
  shift
  curl -fsSL --connect-timeout 15 --retry 3 --retry-delay 2 \
    -H "jshook: $(get_effective_jshook)" "$url" "$@"
}

github_api_json() {
  local url="$1" label="${2:-GitHub API}" tmp attempt max_attempts=3

  tmp="$(mktemp)"
  for attempt in $(seq 1 "$max_attempts"); do
    if curl_fsSL "$url" -o "$tmp" && jq -e . "$tmp" >/dev/null 2>&1; then
      cat "$tmp"
      rm -f "$tmp"
      return 0
    fi

    if [[ "$attempt" -lt "$max_attempts" ]]; then
      yellow "${label} 返回失败或 JSON 不完整，${attempt}/${max_attempts}，稍后重试..." >&2
      sleep 2
    fi
  done

  rm -f "$tmp"
  red "${label} 获取失败，请稍后重试，或检查 VPS 到 api.github.com 的网络。" >&2
  return 1
}
INSTALL_MODE="fake"
LAST_BACKUP_DIR=""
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
SS2022_SERVER_ADDR=""
SUB_ENABLED="0"
SUB_PORT=""
SUB_PATH=""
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
BBRV3_REBOOT_REQUIRED="0"
SING_BOX_VERSION_PRINTED="0"
ACME_HTTP01_HAS_AAAA="0"
DIRECT_SERVER_ADDR=""
declare -a ACME_STANDALONE_LISTEN_ARGS=()
AUTO_ROLLBACK_ARMED="0"
ROLLBACK_IN_PROGRESS="0"

green()  { echo -e "\033[32m$*\033[0m"; }
yellow() { echo -e "\033[33m$*\033[0m"; }
red()    { echo -e "\033[31m$*\033[0m"; }
cyan()   { echo -e "\033[36m$*\033[0m"; }

on_error() {
  local exit_code=$?

  trap - ERR
  red "脚本执行失败，行号: ${BASH_LINENO[0]:-unknown}，退出码: ${exit_code}"

  if [[ "${AUTO_ROLLBACK_ARMED}" == "1" && "${ROLLBACK_IN_PROGRESS}" != "1" && -n "${LAST_BACKUP_DIR}" && -d "${LAST_BACKUP_DIR}" ]]; then
    yellow "检测到安装/维护过程中断，尝试自动回滚到: ${LAST_BACKUP_DIR}"
    ROLLBACK_IN_PROGRESS="1"
    if restore_backup_dir "$LAST_BACKUP_DIR"; then
      green "自动回滚完成"
    else
      red "自动回滚失败，请手动检查备份: ${LAST_BACKUP_DIR}"
    fi
  fi

  exit "$exit_code"
}

trap on_error ERR

pause() {
  read -r -p "按回车继续..." _
}

prompt_reboot_for_bbrv3() {
  local ans=""

  echo
  yellow "BBRv3 内核已安装，新内核必须重启 VPS 后才会生效。"
  yellow "请确认节点信息已保存；按回车立即重启，输入 n 稍后手动重启。"
  read -r -p "立即重启？[Y/n]: " ans
  if [[ -z "$ans" || "$ans" =~ ^[Yy]$ ]]; then
    sync || true
    yellow "正在重启 VPS..."
    if command -v systemctl >/dev/null 2>&1; then
      systemctl reboot || reboot
    else
      reboot
    fi
    exit 0
  fi

  yellow "已取消自动重启。稍后执行 reboot 后，菜单 4 可查看 kernel / tcp_cc。"
}

require_root() {
  if [[ ${EUID} -ne 0 ]]; then
    red "请用 root 运行"
    exit 1
  fi
}

require_supported_os() {
  if [[ ! -r /etc/os-release ]]; then
    red "无法识别系统版本"
    exit 1
  fi

  # shellcheck disable=SC1091
  source /etc/os-release

  if ! command -v apt-get >/dev/null 2>&1; then
    red "当前脚本仅支持 Debian / Ubuntu（apt 系）"
    exit 1
  fi

  case "${ID:-}:${ID_LIKE:-}" in
    debian:*|ubuntu:*|*:debian*)
      ;;
    *)
      yellow "检测到系统: ${PRETTY_NAME:-unknown}"
      yellow "当前脚本按 Debian / Ubuntu 适配，请自行确认兼容性。"
      ;;
  esac
}

install_self_script() {
  local src src_real target_real tmp_file

  mkdir -p "$(dirname "$INSTALL_SCRIPT")"
  src="${BASH_SOURCE[0]:-$0}"

  case "$src" in
    /dev/fd/*|/proc/self/fd/*|/proc/[0-9]*/fd/*)
      src=""
      ;;
  esac

  if [[ -n "$src" && -r "$src" ]]; then
    src_real="$(realpath "$src" 2>/dev/null || printf '%s' "$src")"
    target_real="$(realpath "$INSTALL_SCRIPT" 2>/dev/null || printf '%s' "$INSTALL_SCRIPT")"
    if [[ "$src_real" == "$target_real" ]]; then
      chmod 0755 "$INSTALL_SCRIPT" 2>/dev/null || true
      return 0
    fi
    if install -m 0755 "$src" "$INSTALL_SCRIPT" 2>/dev/null; then
      return 0
    fi
  fi

  if command -v curl >/dev/null 2>&1; then
    tmp_file="$(mktemp)"
    if curl -fsSL "$INSTALL_SCRIPT_URL" -o "$tmp_file" 2>/dev/null; then
      install -m 0755 "$tmp_file" "$INSTALL_SCRIPT"
      rm -f "$tmp_file"
      return 0
    fi
    rm -f "$tmp_file"
  fi

  yellow "未能写入维护脚本副本 ${INSTALL_SCRIPT}，Argo 开机自动刷新将暂不可用。"
  return 1
}

load_state() {
  [[ -f "$STATE_FILE" ]] || return 1
  # shellcheck disable=SC1090
  source "$STATE_FILE"
  normalize_loaded_state
}

normalize_loaded_state() {
  [[ -n "${DOMAIN:-}" ]] || return 0

  normalize_argo_tunnel_state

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
    | sed -E 's#^[[:space:]]+##; s#[[:space:]]+$##; s#^https?://##; s#/.*$##; s#:$##' \
    | tr '[:upper:]' '[:lower:]'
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
  normalize_argo_tunnel_state
  [[ "$ARGO_TUNNEL_MODE" == "named" && -n "${ARGO_FIXED_DOMAIN:-}" && -n "${ARGO_TUNNEL_TOKEN:-}" ]]
}

has_vless_install() {
  [[ -n "${UUID:-}" && -n "${PUBLIC_KEY:-}" && -f "$SING_BOX_CFG" ]]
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

has_sing_box_protocol_install() {
  has_vless_install || has_hy2_install || has_anytls_install || has_ss2022_install || has_argo_install
}

clear_vless_state_for_profile() {
  UUID=""
  XHTTP_PATH=""
  SHORT_ID=""
  PRIVATE_KEY=""
  PUBLIC_KEY=""
  rm -f "$CLIENT_JSON" "$SHARE_TXT" "$SUB_RAW_TXT" "$SUB_B64_TXT" "$NODE_QR_PNG"
  cleanup_generated_nginx_files
}

clear_hy2_state_for_profile() {
  clear_hy2_port_hopping_rules
  systemctl disable --now "$HY2_SERVICE" >/dev/null 2>&1 || true
  rm -rf /etc/hysteria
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
  systemctl disable --now "$MIHOMO_ANYTLS_SERVICE" >/dev/null 2>&1 || true
  rm -rf "$MIHOMO_ANYTLS_DIR"
  rm -f "/etc/systemd/system/${MIHOMO_ANYTLS_SERVICE}" "$ANYTLS_CLIENT_YAML" "$ANYTLS_SHARE_TXT" "$ANYTLS_SUB_RAW_TXT" "$ANYTLS_SUB_B64_TXT" "$ANYTLS_QR_PNG"
  ANYTLS_ENABLED="0"
  ANYTLS_PORT=""
  ANYTLS_PASSWORD=""
  ANYTLS_SERVER_ADDR=""
  ANYTLS_TLS_SNI=""
}

clear_ss2022_state_for_profile() {
  systemctl disable --now "$MIHOMO_SS2022_SERVICE" >/dev/null 2>&1 || true
  rm -rf "$MIHOMO_SS2022_DIR"
  rm -f "/etc/systemd/system/${MIHOMO_SS2022_SERVICE}" "$SS2022_CLIENT_YAML" "$SS2022_SHARE_TXT" "$SS2022_SUB_RAW_TXT" "$SS2022_SUB_B64_TXT" "$SS2022_QR_PNG"
  SS2022_ENABLED="0"
  SS2022_PORT=""
  SS2022_PASSWORD=""
  SS2022_SERVER_ADDR=""
}

clear_argo_state_for_profile() {
  systemctl disable --now "$ARGO_REFRESH_PATH" "$ARGO_REFRESH_TIMER" "$ARGO_REFRESH_SERVICE" "$ARGO_SERVICE" >/dev/null 2>&1 || true
  rm -f "/etc/systemd/system/${ARGO_SERVICE}" "/etc/systemd/system/${ARGO_REFRESH_SERVICE}" "/etc/systemd/system/${ARGO_REFRESH_TIMER}" "/etc/systemd/system/${ARGO_REFRESH_PATH}" \
    "$ARGO_SHARE_TXT" "$ARGO_SUB_RAW_TXT" "$ARGO_SUB_B64_TXT" "$ARGO_QR_PNG" "$ARGO_BOOT_LOG"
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
    systemctl daemon-reload >/dev/null 2>&1 || true
    yellow "已按本次选择清理未选协议的旧安装状态。"
  fi
}

save_state() {
  mkdir -p "$STATE_DIR"
  {
    printf 'DOMAIN=%q\n' "$DOMAIN"
    printf 'EMAIL=%q\n' "$EMAIL"
    printf 'UUID=%q\n' "$UUID"
    printf 'XHTTP_PATH=%q\n' "$XHTTP_PATH"
    printf 'SHORT_ID=%q\n' "$SHORT_ID"
    printf 'PRIVATE_KEY=%q\n' "$PRIVATE_KEY"
    printf 'PUBLIC_KEY=%q\n' "$PUBLIC_KEY"
    printf 'TARGET_PORT=%q\n' "$TARGET_PORT"
      printf 'INSTALL_MODE=%q\n' "$INSTALL_MODE"
      printf 'LAST_BACKUP_DIR=%q\n' "$LAST_BACKUP_DIR"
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
      printf 'SS2022_SERVER_ADDR=%q\n' "$SS2022_SERVER_ADDR"
      printf 'SUB_ENABLED=%q\n' "$SUB_ENABLED"
      printf 'SUB_PORT=%q\n' "$SUB_PORT"
      printf 'SUB_PATH=%q\n' "$SUB_PATH"
      printf 'ARGO_ENABLED=%q\n' "$ARGO_ENABLED"
      printf 'ARGO_LOCAL_PORT=%q\n' "$ARGO_LOCAL_PORT"
      printf 'ARGO_UUID=%q\n' "$ARGO_UUID"
      printf 'ARGO_WS_PATH=%q\n' "$ARGO_WS_PATH"
      printf 'ARGO_DOMAIN=%q\n' "$ARGO_DOMAIN"
      printf 'ARGO_TUNNEL_MODE=%q\n' "$ARGO_TUNNEL_MODE"
      printf 'ARGO_FIXED_DOMAIN=%q\n' "$ARGO_FIXED_DOMAIN"
      printf 'ARGO_TUNNEL_TOKEN=%q\n' "$ARGO_TUNNEL_TOKEN"
      printf 'ARGO_PROTOCOL=%q\n' "$ARGO_PROTOCOL"
      printf 'ARGO_EDGE_IP_VERSION=%q\n' "$ARGO_EDGE_IP_VERSION"
    } > "$STATE_FILE"
  chmod 600 "$STATE_FILE"
}

arm_auto_rollback() {
  if [[ -n "$LAST_BACKUP_DIR" && -d "$LAST_BACKUP_DIR" ]]; then
    AUTO_ROLLBACK_ARMED="1"
  fi
}

disarm_auto_rollback() {
  AUTO_ROLLBACK_ARMED="0"
  ROLLBACK_IN_PROGRESS="0"
}

stop_common_services() {
  systemctl stop nginx 2>/dev/null || true
  systemctl stop apache2 2>/dev/null || true
  systemctl stop caddy 2>/dev/null || true
}

stop_all_related() {
  systemctl stop "$SING_BOX_SERVICE" 2>/dev/null || true
  systemctl stop xray 2>/dev/null || true
  systemctl stop "$HY2_SERVICE" 2>/dev/null || true
  systemctl stop "$MIHOMO_ANYTLS_SERVICE" 2>/dev/null || true
  systemctl stop "$MIHOMO_SS2022_SERVICE" 2>/dev/null || true
  systemctl stop "$SUB_SERVICE" 2>/dev/null || true
  systemctl stop "$ARGO_REFRESH_PATH" 2>/dev/null || true
  systemctl stop "$ARGO_REFRESH_TIMER" 2>/dev/null || true
  systemctl stop "$ARGO_REFRESH_SERVICE" 2>/dev/null || true
  systemctl stop "$ARGO_SERVICE" 2>/dev/null || true
  stop_common_services
}

port_in_use() {
  local port="$1"
  ss -ltn | awk '{print $4}' | grep -Eq "(:|\\])${port}$"
}

port_in_use_udp() {
  local port="$1"
  ss -lun | awk '{print $5}' | grep -Eq "(:|\\])${port}$"
}

show_port_usage() {
  local port="$1"
  ss -ltnp | grep -E "(:|\\])${port}\\b" || true
}

show_udp_port_usage() {
  local port="$1"
  ss -lunp | grep -E "(:|\\])${port}\\b" || true
}

port_used_by_nginx() {
  local port="$1"
  show_port_usage "$port" | grep -qi 'nginx'
}

port_used_by_common_web_service() {
  local port="$1"
  show_port_usage "$port" | grep -Eqi 'nginx|apache2|httpd|caddy'
}

udp_port_used_by_hysteria() {
  local port="$1"
  show_udp_port_usage "$port" | grep -Eqi 'hysteria'
}

pick_hy2_port() {
  local candidate
  while :; do
    candidate="$(shuf -i 2000-65535 -n 1)"
    if ! port_in_use_udp "$candidate"; then
      HY2_PORT="$candidate"
      return 0
    fi
  done
}

pick_anytls_port() {
  local candidate
  while :; do
    candidate="$(shuf -i 2000-65000 -n 1)"
    if ! port_in_use "$candidate"; then
      ANYTLS_PORT="$candidate"
      return 0
    fi
  done
}

pick_ss2022_port() {
  local candidate
  while :; do
    candidate="$(shuf -i 2000-65000 -n 1)"
    if ! port_in_use "$candidate" && ! port_in_use_udp "$candidate"; then
      SS2022_PORT="$candidate"
      return 0
    fi
  done
}

pick_subscription_port() {
  local candidate
  while :; do
    candidate="$(shuf -i 2000-65000 -n 1)"
    if ! port_in_use "$candidate"; then
      SUB_PORT="$candidate"
      return 0
    fi
  done
}

pick_argo_local_port() {
  local candidate preferred="${1:-}"

  if [[ -n "$preferred" ]] && ! port_in_use "$preferred"; then
    ARGO_LOCAL_PORT="$preferred"
    return 0
  fi

  while :; do
    candidate="$(shuf -i 2000-65000 -n 1)"
    if ! port_in_use "$candidate"; then
      ARGO_LOCAL_PORT="$candidate"
      return 0
    fi
  done
}

pick_hy2_port_range() {
  local start end
  while :; do
    HY2_PORT="$(shuf -i 2000-65000 -n 1)"
    start="$(shuf -i 20000-59000 -n 1)"
    end="$((start + 999))"
    if [[ "$HY2_PORT" -ge "$start" && "$HY2_PORT" -le "$end" ]]; then
      continue
    fi
    if ! port_in_use_udp "$HY2_PORT"; then
      HY2_PORT_RANGE="${start}-${end}"
      return 0
    fi
  done
}

clear_hy2_port_hopping_rules() {
  local iptables_range
  if [[ -z "${HY2_PORT:-}" || -z "${HY2_PORT_RANGE:-}" ]]; then
    return 0
  fi

  iptables_range="${HY2_PORT_RANGE/-/:}"
  iptables -t nat -D PREROUTING -p udp --dport "$iptables_range" -j DNAT --to-destination ":$HY2_PORT" >/dev/null 2>&1 || true
  ip6tables -t nat -D PREROUTING -p udp --dport "$iptables_range" -j DNAT --to-destination ":$HY2_PORT" >/dev/null 2>&1 || true
}

apply_hy2_port_hopping_rules() {
  local iptables_range
  if [[ -z "${HY2_PORT:-}" || -z "${HY2_PORT_RANGE:-}" ]]; then
    return 1
  fi

  clear_hy2_port_hopping_rules
  iptables_range="${HY2_PORT_RANGE/-/:}"
  iptables -t nat -A PREROUTING -p udp --dport "$iptables_range" -j DNAT --to-destination ":$HY2_PORT"
  ip6tables -t nat -A PREROUTING -p udp --dport "$iptables_range" -j DNAT --to-destination ":$HY2_PORT" >/dev/null 2>&1 || true
}


list_active_nginx_files() {
  {
    find /etc/nginx/conf.d -maxdepth 1 -type f -name '*.conf' 2>/dev/null || true
    find /etc/nginx/sites-enabled -maxdepth 1 \( -type f -o -type l \) 2>/dev/null | while IFS= read -r f; do
      realpath "$f" 2>/dev/null || true
    done
  } | awk 'NF && !seen[$0]++'
}

nginx_active_config_has_443() {
  local file
  while IFS= read -r file; do
    [[ -f "$file" ]] || continue
    if grep -Eq '^[[:space:]]*listen[[:space:]].*(^|[^0-9])443([[:space:];]|$)' "$file"; then
      return 0
    fi
  done < <(list_active_nginx_files)
  return 1
}

nginx_active_config_mentions_domain() {
  local file
  while IFS= read -r file; do
    [[ -f "$file" ]] || continue
    if grep -Eq "^[[:space:]]*server_name[[:space:]].*\\b${DOMAIN//./\\.}\\b" "$file"; then
      return 0
    fi
  done < <(list_active_nginx_files)
  return 1
}

nginx_active_config_has_target_port() {
  local file
  while IFS= read -r file; do
    [[ -f "$file" ]] || continue
    if grep -Eq "^[[:space:]]*listen[[:space:]].*(127\\.0\\.0\\.1:)?${TARGET_PORT}([[:space:];]|$)" "$file"; then
      return 0
    fi
  done < <(list_active_nginx_files)
  return 1
}

determine_install_mode() {
  local saved_mode=""

  if load_state; then
    saved_mode="${INSTALL_MODE:-}"
  fi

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
      yellow "仍会继续迁移 443 站点，但请确认该域名确实指向当前站点。"
    fi
  else
    green "未检测到现有 Nginx 443 站点，将部署本地伪装站。"
  fi
}

backup_existing_files() {
  local ts copied=0
  ts="$(date +%Y%m%d-%H%M%S)"
  LAST_BACKUP_DIR="${BACKUP_ROOT}/${ts}"

  mkdir -p "$LAST_BACKUP_DIR"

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

  if [[ -f "$STATE_FILE" ]]; then
    mkdir -p "$LAST_BACKUP_DIR$(dirname "$STATE_FILE")"
    cp -a "$STATE_FILE" "$LAST_BACKUP_DIR$STATE_FILE"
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

  if [[ -f "/etc/systemd/system/${SING_BOX_SERVICE}" ]]; then
    mkdir -p "$LAST_BACKUP_DIR/etc/systemd/system"
    cp -a "/etc/systemd/system/${SING_BOX_SERVICE}" "$LAST_BACKUP_DIR/etc/systemd/system/"
    copied=1
  fi

  if [[ -f "$SING_BOX_SERVICE_TUNING" ]]; then
    mkdir -p "$LAST_BACKUP_DIR$(dirname "$SING_BOX_SERVICE_TUNING")"
    cp -a "$SING_BOX_SERVICE_TUNING" "$LAST_BACKUP_DIR$SING_BOX_SERVICE_TUNING"
    copied=1
  fi

  if [[ -f "/etc/systemd/system/${MIHOMO_ANYTLS_SERVICE}" ]]; then
    mkdir -p "$LAST_BACKUP_DIR/etc/systemd/system"
    cp -a "/etc/systemd/system/${MIHOMO_ANYTLS_SERVICE}" "$LAST_BACKUP_DIR/etc/systemd/system/"
    copied=1
  fi

  if [[ -f "/etc/systemd/system/${MIHOMO_SS2022_SERVICE}" ]]; then
    mkdir -p "$LAST_BACKUP_DIR/etc/systemd/system"
    cp -a "/etc/systemd/system/${MIHOMO_SS2022_SERVICE}" "$LAST_BACKUP_DIR/etc/systemd/system/"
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

  for unit_file in "$SUB_SERVICE" "$ARGO_SERVICE" "$ARGO_REFRESH_SERVICE" "$ARGO_REFRESH_TIMER" "$ARGO_REFRESH_PATH"; do
    if [[ -f "/etc/systemd/system/${unit_file}" ]]; then
      mkdir -p "$LAST_BACKUP_DIR/etc/systemd/system"
      cp -a "/etc/systemd/system/${unit_file}" "$LAST_BACKUP_DIR/etc/systemd/system/"
      copied=1
    fi
  done

  for share_file in "$HY2_CLIENT_YAML" "$HY2_CLIENT_OFFICIAL_YAML" "$HY2_CLIENT_SINGBOX_JSON" "$HY2_SHARE_TXT" "$HY2_SUB_RAW_TXT" "$HY2_SUB_NOHOP_RAW_TXT" "$HY2_SUB_B64_TXT" "$HY2_QR_PNG" \
    "$ANYTLS_CLIENT_YAML" "$ANYTLS_SHARE_TXT" "$ANYTLS_SUB_RAW_TXT" "$ANYTLS_SUB_B64_TXT" "$ANYTLS_QR_PNG" \
    "$SS2022_CLIENT_YAML" "$SS2022_SHARE_TXT" "$SS2022_SUB_RAW_TXT" "$SS2022_SUB_B64_TXT" "$SS2022_QR_PNG" \
    "$ARGO_SHARE_TXT" "$ARGO_SUB_RAW_TXT" "$ARGO_SUB_B64_TXT" "$ARGO_QR_PNG" \
    "$COMBO_SUB_RAW_TXT" "$COMBO_SUB_B64_TXT"; do
    if [[ -f "$share_file" ]]; then
      mkdir -p "$LAST_BACKUP_DIR$(dirname "$share_file")"
      cp -a "$share_file" "$LAST_BACKUP_DIR$share_file"
      copied=1
    fi
  done

  if [[ $copied -eq 1 ]]; then
    green "已备份现有配置到: $LAST_BACKUP_DIR"
  else
    rm -rf "$LAST_BACKUP_DIR"
    LAST_BACKUP_DIR=""
    yellow "未检测到需要备份的旧配置"
  fi
}

restore_backup_dir() {
  local backup_dir="$1" restored_sing_box=0

  if [[ -z "$backup_dir" || ! -d "$backup_dir" ]]; then
    red "备份目录不存在: ${backup_dir:-<empty>}"
    return 1
  fi

  stop_all_related

  rm -f "$NGINX_CFG" "$NGINX_REALIP_CFG" "$CLIENT_JSON" "$SHARE_TXT" "$SUB_RAW_TXT" "$SUB_B64_TXT" "$NODE_QR_PNG" \
    "$HY2_CLIENT_YAML" "$HY2_CLIENT_OFFICIAL_YAML" "$HY2_CLIENT_SINGBOX_JSON" "$HY2_SHARE_TXT" "$HY2_SUB_RAW_TXT" "$HY2_SUB_NOHOP_RAW_TXT" "$HY2_SUB_B64_TXT" "$HY2_QR_PNG" \
    "$ANYTLS_CLIENT_YAML" "$ANYTLS_SHARE_TXT" "$ANYTLS_SUB_RAW_TXT" "$ANYTLS_SUB_B64_TXT" "$ANYTLS_QR_PNG" \
    "$SS2022_CLIENT_YAML" "$SS2022_SHARE_TXT" "$SS2022_SUB_RAW_TXT" "$SS2022_SUB_B64_TXT" "$SS2022_QR_PNG" \
    "$SUB_SERVER_SCRIPT" "$ARGO_SHARE_TXT" "$ARGO_SUB_RAW_TXT" "$ARGO_SUB_B64_TXT" "$ARGO_QR_PNG" \
    "$COMBO_SUB_RAW_TXT" "$COMBO_SUB_B64_TXT"
  rm -f "$SING_BOX_CFG"
  rm -f "/etc/systemd/system/${SUB_SERVICE}" "/etc/systemd/system/${ARGO_SERVICE}" "/etc/systemd/system/${ARGO_REFRESH_SERVICE}" "/etc/systemd/system/${ARGO_REFRESH_TIMER}" "/etc/systemd/system/${ARGO_REFRESH_PATH}" \
    "/etc/systemd/system/${SING_BOX_SERVICE}" "/etc/systemd/system/${MIHOMO_ANYTLS_SERVICE}" "/etc/systemd/system/${MIHOMO_SS2022_SERVICE}"
  rm -rf "$WEB_ROOT" "$SSL_DIR" "$MIHOMO_ANYTLS_DIR" "$MIHOMO_SS2022_DIR" "$SUBSCRIPTION_DIR"

  if [[ -d "$backup_dir/etc/nginx" ]]; then
    rm -rf /etc/nginx
    mkdir -p /etc
    cp -a "$backup_dir/etc/nginx" /etc/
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
  else
    rm -rf "$STATE_DIR"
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

  if [[ -f "$backup_dir/etc/systemd/system/${SING_BOX_SERVICE}" ]]; then
    mkdir -p /etc/systemd/system
    cp -a "$backup_dir/etc/systemd/system/${SING_BOX_SERVICE}" "/etc/systemd/system/${SING_BOX_SERVICE}"
  else
    rm -f "/etc/systemd/system/${SING_BOX_SERVICE}"
  fi

  if [[ -f "$backup_dir$SING_BOX_SERVICE_TUNING" ]]; then
    mkdir -p "$(dirname "$SING_BOX_SERVICE_TUNING")"
    cp -a "$backup_dir$SING_BOX_SERVICE_TUNING" "$SING_BOX_SERVICE_TUNING"
  else
    rm -f "$SING_BOX_SERVICE_TUNING"
  fi

  if [[ -f "$backup_dir/etc/systemd/system/${MIHOMO_ANYTLS_SERVICE}" ]]; then
    mkdir -p /etc/systemd/system
    cp -a "$backup_dir/etc/systemd/system/${MIHOMO_ANYTLS_SERVICE}" "/etc/systemd/system/${MIHOMO_ANYTLS_SERVICE}"
  else
    rm -f "/etc/systemd/system/${MIHOMO_ANYTLS_SERVICE}"
  fi

  if [[ -f "$backup_dir/etc/systemd/system/${MIHOMO_SS2022_SERVICE}" ]]; then
    mkdir -p /etc/systemd/system
    cp -a "$backup_dir/etc/systemd/system/${MIHOMO_SS2022_SERVICE}" "/etc/systemd/system/${MIHOMO_SS2022_SERVICE}"
  else
    rm -f "/etc/systemd/system/${MIHOMO_SS2022_SERVICE}"
  fi

  if [[ -f "$backup_dir$SUB_SERVER_SCRIPT" ]]; then
    mkdir -p "$(dirname "$SUB_SERVER_SCRIPT")"
    cp -a "$backup_dir$SUB_SERVER_SCRIPT" "$SUB_SERVER_SCRIPT"
  fi

  if [[ -f "$backup_dir$INSTALL_SCRIPT" ]]; then
    mkdir -p "$(dirname "$INSTALL_SCRIPT")"
    cp -a "$backup_dir$INSTALL_SCRIPT" "$INSTALL_SCRIPT"
  fi

  for unit_file in "$SUB_SERVICE" "$ARGO_SERVICE" "$ARGO_REFRESH_SERVICE" "$ARGO_REFRESH_TIMER" "$ARGO_REFRESH_PATH"; do
    if [[ -f "$backup_dir/etc/systemd/system/${unit_file}" ]]; then
      mkdir -p /etc/systemd/system
      cp -a "$backup_dir/etc/systemd/system/${unit_file}" "/etc/systemd/system/${unit_file}"
    else
      rm -f "/etc/systemd/system/${unit_file}"
    fi
  done

  for share_file in "$HY2_CLIENT_YAML" "$HY2_CLIENT_OFFICIAL_YAML" "$HY2_CLIENT_SINGBOX_JSON" "$HY2_SHARE_TXT" "$HY2_SUB_RAW_TXT" "$HY2_SUB_NOHOP_RAW_TXT" "$HY2_SUB_B64_TXT" "$HY2_QR_PNG" \
    "$ANYTLS_CLIENT_YAML" "$ANYTLS_SHARE_TXT" "$ANYTLS_SUB_RAW_TXT" "$ANYTLS_SUB_B64_TXT" "$ANYTLS_QR_PNG" \
    "$SS2022_CLIENT_YAML" "$SS2022_SHARE_TXT" "$SS2022_SUB_RAW_TXT" "$SS2022_SUB_B64_TXT" "$SS2022_QR_PNG" \
    "$ARGO_SHARE_TXT" "$ARGO_SUB_RAW_TXT" "$ARGO_SUB_B64_TXT" "$ARGO_QR_PNG" \
    "$COMBO_SUB_RAW_TXT" "$COMBO_SUB_B64_TXT"; do
    if [[ -f "$backup_dir$share_file" ]]; then
      mkdir -p "$(dirname "$share_file")"
      cp -a "$backup_dir$share_file" "$share_file"
    else
      rm -f "$share_file"
    fi
  done

  systemctl daemon-reload >/dev/null 2>&1 || true

  if [[ -d /etc/nginx && -x "$(command -v nginx 2>/dev/null)" ]]; then
    nginx -t
    systemctl enable nginx >/dev/null 2>&1 || true
    systemctl restart nginx
  fi

  if [[ -f "$SING_BOX_CFG" ]]; then
    install_sing_box
    "$SING_BOX_BIN" check -c "$SING_BOX_CFG"
    systemctl enable "$SING_BOX_SERVICE" >/dev/null 2>&1 || true
    systemctl restart "$SING_BOX_SERVICE"
    restored_sing_box=1
    disable_legacy_protocol_services
  else
    systemctl disable --now "$SING_BOX_SERVICE" >/dev/null 2>&1 || true
  fi

  if [[ "$restored_sing_box" != "1" && -f "$XRAY_CFG" && -x "$(command -v xray 2>/dev/null)" ]]; then
    xray run -test -c "$XRAY_CFG"
    systemctl enable xray >/dev/null 2>&1 || true
    systemctl restart xray
  else
    systemctl disable --now xray >/dev/null 2>&1 || true
  fi

  if [[ "$restored_sing_box" != "1" && -f "$HYSTERIA_CFG" && -x "$(command -v hysteria 2>/dev/null)" ]]; then
    systemctl enable "$HY2_SERVICE" >/dev/null 2>&1 || true
    systemctl restart "$HY2_SERVICE"
  else
    systemctl disable --now "$HY2_SERVICE" >/dev/null 2>&1 || true
  fi

  if [[ "$restored_sing_box" != "1" && -f "$MIHOMO_ANYTLS_CFG" && -x "$MIHOMO_BIN" ]]; then
    systemctl enable "$MIHOMO_ANYTLS_SERVICE" >/dev/null 2>&1 || true
    systemctl restart "$MIHOMO_ANYTLS_SERVICE"
  else
    systemctl disable --now "$MIHOMO_ANYTLS_SERVICE" >/dev/null 2>&1 || true
  fi

  if [[ "$restored_sing_box" != "1" && -f "$MIHOMO_SS2022_CFG" && -x "$MIHOMO_BIN" ]]; then
    systemctl enable "$MIHOMO_SS2022_SERVICE" >/dev/null 2>&1 || true
    systemctl restart "$MIHOMO_SS2022_SERVICE"
  else
    systemctl disable --now "$MIHOMO_SS2022_SERVICE" >/dev/null 2>&1 || true
  fi

  if [[ -f "/etc/systemd/system/${SUB_SERVICE}" && -x "$SUB_SERVER_SCRIPT" && -d "$SUBSCRIPTION_DIR" && -s "$SSL_DIR/fullchain.cer" && -s "$SSL_DIR/private.key" ]]; then
    systemctl enable "$SUB_SERVICE" >/dev/null 2>&1 || true
    systemctl restart "$SUB_SERVICE"
  else
    systemctl disable --now "$SUB_SERVICE" >/dev/null 2>&1 || true
  fi

  if [[ -f "/etc/systemd/system/${ARGO_SERVICE}" && -x "$CLOUDFLARED_BIN" && ( -f "$SING_BOX_CFG" || -f "$XRAY_CFG" ) ]]; then
    systemctl enable "$ARGO_SERVICE" >/dev/null 2>&1 || true
    if [[ -f "/etc/systemd/system/${ARGO_REFRESH_SERVICE}" && -f "/etc/systemd/system/${ARGO_REFRESH_TIMER}" && -f "/etc/systemd/system/${ARGO_REFRESH_PATH}" ]]; then
      enable_argo_refresh_automation
    fi
    systemctl restart "$ARGO_SERVICE"
  else
    systemctl disable --now "$ARGO_REFRESH_PATH" "$ARGO_REFRESH_TIMER" "$ARGO_REFRESH_SERVICE" >/dev/null 2>&1 || true
    systemctl disable --now "$ARGO_SERVICE" >/dev/null 2>&1 || true
  fi

  green "已恢复备份: $backup_dir"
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

install_packages() {
  export DEBIAN_FRONTEND=noninteractive
  apt-get update
  apt-get install -y curl wget socat openssl nginx jq ca-certificates python3 qrencode iptables nftables gzip cron kmod procps gnupg lsb-release || \
    apt-get install -y curl wget socat openssl nginx jq ca-certificates python3 qrencode iptables nftables gzip kmod procps gnupg lsb-release
  if command -v systemctl >/dev/null 2>&1; then
    systemctl enable --now cron >/dev/null 2>&1 || systemctl enable --now crond >/dev/null 2>&1 || true
  fi
  if [[ "${1:-1}" == "1" ]]; then
    enable_bbr
  fi
}

download_xanmod_key() {
  local output="$1"
  local url tmp
  local urls=(
    "https://dl.xanmod.org/archive.key"
    "https://gitlab.com/afrd.gpg"
  )

  for url in "${urls[@]}"; do
    tmp="$(mktemp)"
    yellow "尝试下载 XanMod GPG key: ${url}"

    if curl -fsSL --retry 2 --connect-timeout 10 --max-time 30 -A "Mozilla/5.0" "$url" -o "$tmp" 2>/dev/null \
      && grep -q "BEGIN PGP PUBLIC KEY BLOCK" "$tmp"; then
      mv "$tmp" "$output"
      return 0
    fi

    rm -f "$tmp"
    if command -v wget >/dev/null 2>&1; then
      tmp="$(mktemp)"
      if wget -q --tries=2 --timeout=30 --user-agent="Mozilla/5.0" -O "$tmp" "$url" \
        && grep -q "BEGIN PGP PUBLIC KEY BLOCK" "$tmp"; then
        mv "$tmp" "$output"
        return 0
      fi
      rm -f "$tmp"
    fi
  done

  red "XanMod GPG key 下载失败，可能是当前 VPS 到 dl.xanmod.org / gitlab.com 被阻断。"
  return 1
}

detect_apt_codename() {
  local codename=""

  if command -v lsb_release >/dev/null 2>&1; then
    codename="$(lsb_release -sc 2>/dev/null || true)"
  fi

  if [[ -z "$codename" && -r /etc/os-release ]]; then
    # shellcheck disable=SC1091
    source /etc/os-release
    codename="${VERSION_CODENAME:-${UBUNTU_CODENAME:-}}"
  fi

  printf '%s' "$codename"
}

cpu_supports_x86_64_v3() {
  local flags flag
  local required_flags=(cx16 lahf_lm popcnt sse4_1 sse4_2 ssse3 avx avx2 bmi1 bmi2 f16c fma abm movbe xsave osxsave)

  [[ "$(uname -m)" == "x86_64" ]] || return 1

  if [[ -x /lib64/ld-linux-x86-64.so.2 ]] && /lib64/ld-linux-x86-64.so.2 --help 2>/dev/null | grep -q 'x86-64-v3 (supported'; then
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
      if printf '%s\n' "$help" | grep -q "x86-64-v${level} (supported"; then
        printf '%s' "$level"
        return 0
      fi
    done
  fi

  flags="$(awk -F: '/^flags[[:space:]]*:/ {print " " $2 " "; exit}' /proc/cpuinfo 2>/dev/null || true)"
  [[ -n "$flags" ]] || return 1

  if [[ "$flags" == *" avx512f "* && "$flags" == *" avx512bw "* && "$flags" == *" avx512cd "* && "$flags" == *" avx512dq "* && "$flags" == *" avx512vl "* ]]; then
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
  local pkg="$1"
  apt-cache policy "$pkg" 2>/dev/null | awk '/Candidate:/ {print $2; exit}' | grep -vqE '^\(none\)$|^$'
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
  printf 'deb [signed-by=%s] http://deb.xanmod.org %s main\n' "$XANMOD_KEYRING" "$codename" > "$XANMOD_APT_LIST"

  if ! apt-get update; then
    yellow "XanMod 源刷新失败，将跳过强制更换内核并继续安装协议。"
    enable_bbr
    return 0
  fi
  install_pkg="$(select_xanmod_package "$cpu_level" || true)"
  if [[ -z "$install_pkg" ]]; then
    yellow "XanMod 源中未找到适配 x86-64-v${cpu_level} 的可用内核包。"
    yellow "将跳过强制更换 XanMod 内核，继续安装协议并应用当前内核可用的 TCP/BBR 调优。"
    enable_bbr
    return 0
  fi
  yellow "将安装 XanMod 内核包：${install_pkg}"
  if [[ "$cpu_level" == "4" && "$install_pkg" == *x64v3* ]]; then
    yellow "说明：XanMod 当前常用包以 x64v3 为主，x86-64-v4 CPU 使用 x64v3 包。"
  fi

  if ! apt-get install -y "$install_pkg"; then
    yellow "${install_pkg} 安装失败，将跳过强制更换 XanMod 内核，继续安装协议。"
    enable_bbr
    return 0
  fi
  set_grub_default_first_entry
  refresh_grub_config
  enable_bbr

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
    printf '64'
  elif [[ "$mem_mb" -lt 512 ]]; then
    printf '8'
  elif [[ "$mem_mb" -lt 1024 ]]; then
    printf '16'
  elif [[ "$mem_mb" -lt 2048 ]]; then
    printf '32'
  else
    printf '64'
  fi
}

clean_bbr_sysctl_conflicts() {
  local file="/etc/sysctl.conf"

  if [[ -f "$file" ]]; then
    if [[ ! -f "${file}.${APP_NAME}.bak" ]]; then
      cp -a "$file" "${file}.${APP_NAME}.bak" 2>/dev/null || true
    fi
    sed -i -E '/^[[:space:]]*net\.(core\.(default_qdisc|rmem_max|wmem_max|optmem_max|somaxconn|netdev_max_backlog)|ipv4\.(tcp_congestion_control|tcp_rmem|tcp_wmem|tcp_fastopen|tcp_mtu_probing|tcp_notsent_lowat|tcp_tw_reuse|tcp_fin_timeout|tcp_max_tw_buckets|tcp_slow_start_after_idle|tcp_syncookies|udp_rmem_min|udp_wmem_min))[[:space:]]*=/s/^/# disabled by vless-xhttp-reality-self: /' "$file" 2>/dev/null || true
  fi

  if [[ -L /etc/sysctl.d/99-sysctl.conf ]]; then
    rm -f /etc/sysctl.d/99-sysctl.conf 2>/dev/null || true
  fi
}

clean_dual_stack_sysctl_conflicts() {
  local file="/etc/sysctl.conf"

  if [[ -f "$file" ]]; then
    if [[ ! -f "${file}.${APP_NAME}.bak" ]]; then
      cp -a "$file" "${file}.${APP_NAME}.bak" 2>/dev/null || true
    fi
    sed -i -E '/^[[:space:]]*net\.ipv6\.bindv6only[[:space:]]*=/s/^/# disabled by vless-xhttp-reality-self: /' "$file" 2>/dev/null || true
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

  if ! command -v sysctl >/dev/null 2>&1; then
    yellow "未找到 sysctl，无法自动设置 IPv6 双栈监听；将继续写入配置。"
    return 0
  fi

  clean_dual_stack_sysctl_conflicts
  mkdir -p "$(dirname "$DUAL_STACK_SYSCTL")"
  cat > "$DUAL_STACK_SYSCTL" <<EOF
# Generated by ${APP_NAME}. Keep IPv6 wildcard listeners dual-stack.
net.ipv6.bindv6only = 0
EOF

  if ! sysctl -e -p "$DUAL_STACK_SYSCTL" >/dev/null 2>&1; then
    yellow "IPv6 双栈监听参数应用失败；如域名使用 AAAA，请确认系统允许 IPv6 socket 接收 IPv4 映射连接。"
  fi
}

enable_bbr() {
  local buffer_bytes buffer_mb cc core_buffer_bytes optmem_bytes qdisc available want_bbr=0

  if ! command -v sysctl >/dev/null 2>&1; then
    yellow "未找到 sysctl，已跳过 TCP/BBR 调优。"
    return 0
  fi

  clean_bbr_sysctl_conflicts
  buffer_mb="$(calculate_bbr_buffer_mb)"
  buffer_bytes=$((buffer_mb * 1024 * 1024))
  core_buffer_bytes=$((buffer_bytes * 2))
  if [[ "$core_buffer_bytes" -gt 134217728 ]]; then
    core_buffer_bytes=134217728
  fi
  optmem_bytes="$buffer_bytes"
  if [[ "$optmem_bytes" -gt 67108864 ]]; then
    optmem_bytes=67108864
  fi

  modprobe tcp_bbr >/dev/null 2>&1 || true
  available="$(sysctl -n net.ipv4.tcp_available_congestion_control 2>/dev/null || true)"
  if printf '%s\n' "$available" | grep -qw bbr; then
    want_bbr=1
  else
    yellow "当前内核未提供 BBR，将先应用通用 TCP 调优。可用拥塞控制: ${available:-unknown}"
  fi

  cat > "$BBR_SYSCTL" <<EOF
# Generated by ${APP_NAME}. Optimized for TCP proxy throughput and latency.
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
net.ipv4.tcp_max_tw_buckets = 5000
net.ipv4.tcp_keepalive_time = 60
net.ipv4.tcp_keepalive_intvl = 10
net.ipv4.tcp_keepalive_probes = 6
net.ipv4.tcp_syncookies = 1
net.ipv4.udp_rmem_min = 8192
net.ipv4.udp_wmem_min = 8192
net.ipv4.ip_local_port_range = 1024 65535
fs.file-max = 2097152
EOF

  if [[ "$want_bbr" == "1" ]]; then
    printf 'net.ipv4.tcp_congestion_control = bbr\n' >> "$BBR_SYSCTL"
  fi

  sysctl -e -p "$BBR_SYSCTL" >/dev/null 2>&1 || true

  cc="$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || true)"
  qdisc="$(sysctl -n net.core.default_qdisc 2>/dev/null || true)"
  if [[ "$cc" == "bbr" ]]; then
    green "TCP/BBR 调优已应用：tcp_congestion_control=${cc}, default_qdisc=${qdisc:-unknown}, tcp_buffer=${buffer_mb}MB"
  else
    green "TCP 调优已应用；当前拥塞控制为: ${cc:-unknown}, default_qdisc=${qdisc:-unknown}, tcp_buffer=${buffer_mb}MB"
  fi
}

write_service_limit_dropin() {
  local dir="$1"
  local file="$2"

  if ! command -v systemctl >/dev/null 2>&1; then
    return 0
  fi

  mkdir -p "$dir"
  cat > "$file" <<EOF
[Service]
LimitNOFILE=1048576
TasksMax=infinity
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
  if command -v sing-box >/dev/null 2>&1; then
    command -v sing-box
    return 0
  fi

  if [[ -x "$SING_BOX_BIN" ]]; then
    printf '%s\n' "$SING_BOX_BIN"
    return 0
  fi

  return 1
}

install_sing_box() {
  local bin version_line

  if ! bin="$(sing_box_cmd 2>/dev/null)"; then
    yellow "正在安装 sing-box..."
    bash <(curl_fsSL https://sing-box.app/install.sh)
    bin="$(sing_box_cmd 2>/dev/null || true)"
  fi

  if [[ -z "$bin" || ! -x "$bin" ]]; then
    red "sing-box 安装失败：未找到可执行文件"
    return 1
  fi

  SING_BOX_BIN="$bin"
  if [[ "${SING_BOX_VERSION_PRINTED:-0}" != "1" ]]; then
    version_line="$("$SING_BOX_BIN" version | head -n 1 || true)"
    if [[ -n "$version_line" ]]; then
      green "sing-box 已就绪：${version_line}"
    fi
    SING_BOX_VERSION_PRINTED="1"
  fi
}

install_xray() {
  install_sing_box
}

install_acme() {
  local tmp_dir=""
  if [[ ! -x "$ACME_SH" ]]; then
    yellow "正在安装 acme.sh..."
    if ! curl_fsSL https://get.acme.sh | sh -s email="$EMAIL" --force; then
      yellow "get.acme.sh 安装失败，尝试 GitHub archive 兜底安装。"
    fi
  fi

  if [[ ! -x "$ACME_SH" ]]; then
    tmp_dir="$(mktemp -d)"
    curl_fsSL https://github.com/acmesh-official/acme.sh/archive/master.tar.gz -o "${tmp_dir}/acme.sh.tar.gz"
    tar -xzf "${tmp_dir}/acme.sh.tar.gz" -C "$tmp_dir"
    (
      cd "${tmp_dir}/acme.sh-master"
      ./acme.sh --install --force -m "$EMAIL"
    )
    rm -rf "$tmp_dir"
  fi

  if [[ ! -x "$ACME_SH" ]]; then
    red "acme.sh 安装失败：未找到 ${ACME_SH}"
    exit 1
  fi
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

  openssl x509 -checkend 0 -noout -in "$SSL_DIR/fullchain.cer" >/dev/null 2>&1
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

install_cert_pair() {
  local cert_file="$1" key_file="$2"

  cert_pair_is_usable "$cert_file" "$key_file" || return 1
  mkdir -p "$SSL_DIR"
  if [[ "$(readlink -f "$cert_file" 2>/dev/null || true)" != "$(readlink -f "$SSL_DIR/fullchain.cer" 2>/dev/null || true)" ]]; then
    install -m 0644 "$cert_file" "$SSL_DIR/fullchain.cer"
  fi
  if [[ "$(readlink -f "$key_file" 2>/dev/null || true)" != "$(readlink -f "$SSL_DIR/private.key" 2>/dev/null || true)" ]]; then
    install -m 0600 "$key_file" "$SSL_DIR/private.key"
  fi
  chmod 600 "$SSL_DIR/private.key" || true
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
  python3 - "$value" <<'PY'
import ipaddress
import sys

try:
    ip = ipaddress.ip_address(sys.argv[1])
except ValueError:
    sys.exit(1)

sys.exit(0 if ip.version == 4 and ip.is_global else 1)
PY
}

detect_public_ipv4() {
  local ip url
  for url in \
    "https://api.ipify.org" \
    "https://ipv4.icanhazip.com" \
    "https://ifconfig.me/ip"; do
    ip="$(curl -4 -fsS --connect-timeout 5 --max-time 10 "$url" 2>/dev/null | tr -d '[:space:]' || true)"
    if [[ -n "$ip" ]] && is_global_ipv4 "$ip"; then
      printf '%s\n' "$ip"
      return 0
    fi
  done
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

install_cert_from_acme_cache() {
  if [[ ! -x "$ACME_SH" ]]; then
    return 1
  fi

  "$ACME_SH" --install-cert -d "$DOMAIN" --ecc \
    --fullchain-file "$SSL_DIR/fullchain.cer" \
    --key-file "$SSL_DIR/private.key" \
    --reloadcmd "systemctl reload nginx || true" >/dev/null 2>&1 || return 1

  chmod 600 "$SSL_DIR/private.key" || true
  cert_matches_domain && cert_is_currently_valid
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
  mkdir -p "$SSL_DIR"

  if cert_matches_domain && cert_is_currently_valid; then
    green "检测到当前域名已有可用证书，跳过重新申请。"
    yellow "如需强制更新证书，请使用菜单 2。"
    chmod 600 "$SSL_DIR/private.key" || true
    return 0
  fi

  if restore_cert_from_known_locations; then
    return 0
  fi

  if install_cert_from_acme_cache; then
    green "已从 acme.sh 缓存恢复证书，无需重新下单。"
    return 0
  fi

  stop_common_services

  if port_in_use 80; then
    red "申请证书前检测到 80 端口被占用"
    show_port_usage 80
    exit 1
  fi

  prepare_acme_http01 || return 1

  "$ACME_SH" --set-default-ca --server letsencrypt || true
  if ! "$ACME_SH" --issue -d "$DOMAIN" --standalone "${ACME_STANDALONE_LISTEN_ARGS[@]}" --keylength ec-256 --force; then
    yellow "证书申请失败，正在尝试复用 acme.sh 缓存或脚本备份中的旧证书。"
    if install_cert_from_acme_cache || restore_cert_from_known_locations; then
      green "已恢复可用证书，继续安装。"
      return 0
    fi
    print_acme_http01_failure_hint
    red "证书申请失败且未找到可复用证书。"
    red "如果是 Let's Encrypt exact set 限流，请等提示的 retry after 时间之后再重试，或临时换一个子域名。"
    return 1
  fi

  if ! "$ACME_SH" --install-cert -d "$DOMAIN" --ecc \
    --fullchain-file "$SSL_DIR/fullchain.cer" \
    --key-file "$SSL_DIR/private.key" \
    --reloadcmd "systemctl reload nginx || true"; then
    yellow "证书安装到 ${SSL_DIR} 失败，尝试复用本机已有证书。"
    restore_cert_from_known_locations || return 1
  fi

  chmod 600 "$SSL_DIR/private.key" || true
  cert_matches_domain && cert_is_currently_valid
}

cleanup_generated_nginx_files() {
  rm -f "$NGINX_CFG" "$NGINX_REALIP_CFG"
}

write_fake_site() {
  mkdir -p "$WEB_ROOT"
  cat > "${WEB_ROOT}/index.html" <<EOF
<!doctype html>
<html lang="zh-CN">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width,initial-scale=1">
  <title>${DOMAIN}</title>
  <style>
    body{font-family:system-ui,-apple-system,Segoe UI,Roboto,Arial,sans-serif;background:#f6f7fb;margin:0}
    .box{max-width:520px;margin:12vh auto;background:#fff;padding:32px;border-radius:16px;box-shadow:0 10px 30px rgba(0,0,0,.08)}
    h1{margin:0 0 12px;font-size:26px}
    p{color:#555;line-height:1.7}
    input{width:100%;padding:12px;margin:8px 0;border:1px solid #ddd;border-radius:10px;box-sizing:border-box}
    button{width:100%;padding:12px;background:#111;color:#fff;border:0;border-radius:10px;cursor:pointer}
  </style>
</head>
<body>
  <div class="box">
    <h1>Member Login</h1>
    <p>Welcome back. Please sign in to continue.</p>
    <input placeholder="Email">
    <input placeholder="Password" type="password">
    <button>Sign in</button>
  </div>
</body>
</html>
EOF
}

write_nginx_fake_conf() {
  mkdir -p /etc/nginx/conf.d
  rm -f /etc/nginx/sites-enabled/default /etc/nginx/conf.d/default.conf 2>/dev/null || true

  cat > "$NGINX_CFG" <<EOF
server {
    listen 80;
    listen [::]:80;
    server_name ${DOMAIN};

    location / {
        return 301 https://\$host\$request_uri;
    }
}

server {
    listen 127.0.0.1:${TARGET_PORT} ssl default_server;
    ssl_reject_handshake on;
    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_session_timeout 1h;
    ssl_session_cache shared:SSL:10m;
}

server {
    listen 127.0.0.1:${TARGET_PORT} ssl http2;
    server_name ${DOMAIN};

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
  systemctl enable nginx >/dev/null 2>&1 || true
  systemctl restart nginx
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

    m = re.match(r'^(\s*)listen\s+([^;]*?)\s*;\s*$', line)
    if not m:
        out.append(line)
        continue

    indent, inner = m.groups()
    if f"127.0.0.1:{target_port}" not in inner and f"localhost:{target_port}" not in inner:
        out.append(line)
        continue

    parts = [part for part in inner.split() if part != "proxy_protocol"]
    new_line = f"{indent}listen {' '.join(parts)};"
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

  if nginx_active_config_has_target_port && ! nginx_active_config_has_443; then
    yellow "检测到 Nginx 已监听在 127.0.0.1:${TARGET_PORT}，跳过重复迁移"
    cleanup_generated_nginx_files
    write_nginx_realip_conf
    strip_nginx_proxy_protocol_for_target_port
    nginx -t
    systemctl enable nginx >/dev/null 2>&1 || true
    systemctl restart nginx
    return 0
  fi

  while IFS= read -r file; do
    [[ -f "$file" ]] || continue

    if ! grep -Eq '^[[:space:]]*listen[[:space:]].*443([[:space:];]|$)' "$file"; then
      continue
    fi

    TARGET_PORT_ENV="$TARGET_PORT" APP_NAME_ENV="$APP_NAME" python3 - "$file" <<'PY'
import pathlib
import re
import sys

path = pathlib.Path(sys.argv[1])
target_port = sys.argv[2] if len(sys.argv) > 2 else None
if target_port is None:
    target_port = pathlib.os.environ["TARGET_PORT_ENV"]
app_name = pathlib.os.environ["APP_NAME_ENV"]

text = path.read_text(encoding="utf-8")
out = []
changed = False

for line in text.splitlines(True):
    if re.match(r'^\s*#', line):
        out.append(line)
        continue

    if re.search(r'^\s*listen\s+\[::\]:443\b', line):
        indent = re.match(r'^(\s*)', line).group(1)
        suffix = "\n" if line.endswith("\n") else ""
        out.append(f"{indent}# migrated by {app_name}: {line.lstrip().rstrip()}{suffix}")
        changed = True
        continue

    m = re.match(r'^(\s*)listen\s+([^;]*?)\s*;\s*$', line)
    if not m:
        out.append(line)
        continue

    indent, inner = m.groups()
    if not re.search(r'(^|[\s:])443($|[\s])', inner):
        out.append(line)
        continue

    parts = inner.split()
    new_parts = []
    replaced = False

    for part in parts:
        if not replaced and (part == '443' or part == '*:443' or part.endswith(':443') or part == '[::]:443'):
            replaced = True
            continue
        if part in ('default_server', 'proxy_protocol'):
            continue
        new_parts.append(part)

    if not replaced:
        out.append(line)
        continue

    new_line = f"{indent}listen 127.0.0.1:{target_port}"
    if new_parts:
        new_line += " " + " ".join(new_parts)
    new_line += ";\n" if line.endswith("\n") else ";"

    out.append(new_line)
    changed = True

if changed:
    path.write_text("".join(out), encoding="utf-8")
PY
  done < <(list_active_nginx_files)

  if nginx_active_config_has_target_port; then
    changed=1
  fi

  if [[ $changed -ne 1 ]]; then
    if nginx_active_config_has_target_port; then
      yellow "检测到 Nginx 已监听在 127.0.0.1:${TARGET_PORT}，跳过重复迁移"
    else
      red "未检测到可迁移的 Nginx 443 配置"
      exit 1
    fi
  fi

  cleanup_generated_nginx_files
  write_nginx_realip_conf
  strip_nginx_proxy_protocol_for_target_port

  nginx -t
  systemctl enable nginx >/dev/null 2>&1 || true
  systemctl restart nginx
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
  systemctl disable --now xray "$HY2_SERVICE" "$MIHOMO_ANYTLS_SERVICE" "$MIHOMO_SS2022_SERVICE" >/dev/null 2>&1 || true
}

sing_box_has_enabled_inbound() {
  [[ -n "${UUID:-}" && -n "${PRIVATE_KEY:-}" && -n "${PUBLIC_KEY:-}" && -n "${SHORT_ID:-}" ]] && return 0
  [[ "${HY2_ENABLED:-0}" == "1" && -n "${HY2_PORT:-}" && -n "${HY2_PASSWORD:-}" ]] && return 0
  [[ "${ANYTLS_ENABLED:-0}" == "1" && -n "${ANYTLS_PORT:-}" && -n "${ANYTLS_PASSWORD:-}" ]] && return 0
  [[ "${SS2022_ENABLED:-0}" == "1" && -n "${SS2022_PORT:-}" && -n "${SS2022_PASSWORD:-}" ]] && return 0
  [[ "${ARGO_ENABLED:-0}" == "1" && -n "${ARGO_LOCAL_PORT:-}" && -n "${ARGO_UUID:-}" && -n "${ARGO_WS_PATH:-}" ]] && return 0
  return 1
}

write_sing_box_service() {
  cat > "/etc/systemd/system/${SING_BOX_SERVICE}" <<EOF
[Unit]
Description=${APP_NAME} sing-box service
Documentation=https://sing-box.sagernet.org
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=${SING_BOX_BIN} run -c ${SING_BOX_CFG}
Restart=on-failure
RestartSec=5s
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
EOF
}

write_sing_box_config() {
  local public_listen tmp_cfg

  install_sing_box
  disable_legacy_protocol_services

  if ! sing_box_has_enabled_inbound; then
    systemctl disable --now "$SING_BOX_SERVICE" >/dev/null 2>&1 || true
    rm -f "$SING_BOX_CFG"
    return 0
  fi

  ensure_dual_stack_ipv6_bind
  public_listen="$(public_sing_box_listen_addr)"
  mkdir -p "$SING_BOX_DIR"
  tmp_cfg="$(mktemp)"

  jq -n \
    --arg domain "${DOMAIN:-}" \
    --arg uuid "${UUID:-}" \
    --arg private_key "${PRIVATE_KEY:-}" \
    --arg public_key "${PUBLIC_KEY:-}" \
    --arg short_id "${SHORT_ID:-}" \
    --arg target_port "${TARGET_PORT:-$DEFAULT_TARGET_PORT}" \
    --arg cert_path "${SSL_DIR}/fullchain.cer" \
    --arg key_path "${SSL_DIR}/private.key" \
    --arg hy2_enabled "${HY2_ENABLED:-0}" \
    --arg hy2_port "${HY2_PORT:-}" \
    --arg hy2_password "${HY2_PASSWORD:-}" \
    --arg hy2_tls_sni "${HY2_TLS_SNI:-${DOMAIN:-}}" \
    --arg hy2_obfs_enabled "${HY2_OBFS_ENABLED:-0}" \
    --arg hy2_obfs_password "${HY2_OBFS_PASSWORD:-}" \
    --arg anytls_enabled "${ANYTLS_ENABLED:-0}" \
    --arg anytls_port "${ANYTLS_PORT:-}" \
    --arg anytls_password "${ANYTLS_PASSWORD:-}" \
    --arg anytls_tls_sni "${ANYTLS_TLS_SNI:-${DOMAIN:-}}" \
    --arg ss2022_enabled "${SS2022_ENABLED:-0}" \
    --arg ss2022_port "${SS2022_PORT:-}" \
    --arg ss2022_cipher "${SS2022_CIPHER:-}" \
    --arg ss2022_password "${SS2022_PASSWORD:-}" \
    --arg argo_enabled "${ARGO_ENABLED:-0}" \
    --arg argo_local_port "${ARGO_LOCAL_PORT:-}" \
    --arg argo_uuid "${ARGO_UUID:-}" \
    --arg argo_ws_path "${ARGO_WS_PATH:-}" \
    --arg public_listen "$public_listen" '
[
  (if $uuid != "" and $private_key != "" and $public_key != "" and $short_id != "" then
    {
      "type": "vless",
      "tag": "vless-tcp-reality-in",
      "listen": $public_listen,
      "listen_port": 443,
      "users": [
        {
          "name": "vless",
          "uuid": $uuid
        }
      ],
      "tls": {
        "enabled": true,
        "server_name": $domain,
        "reality": {
          "enabled": true,
          "handshake": {
            "server": "127.0.0.1",
            "server_port": ($target_port | tonumber)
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
      "users": [
        {
          "name": "hy2",
          "password": $hy2_password
        }
      ],
      "tls": {
        "enabled": true,
        "server_name": $hy2_tls_sni,
        "alpn": [
          "h3"
        ],
        "certificate_path": $cert_path,
        "key_path": $key_path
      }
    } + (if $hy2_obfs_enabled == "1" and $hy2_obfs_password != "" then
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
      "users": [
        {
          "name": "anytls",
          "password": $anytls_password
        }
      ],
      "padding_scheme": [],
      "tls": {
        "enabled": true,
        "server_name": $anytls_tls_sni,
        "certificate_path": $cert_path,
        "key_path": $key_path
      }
    }
  else empty end),
  (if $ss2022_enabled == "1" and $ss2022_port != "" and $ss2022_cipher != "" and $ss2022_password != "" then
    {
      "type": "shadowsocks",
      "tag": "ss2022-in",
      "listen": $public_listen,
      "listen_port": ($ss2022_port | tonumber),
      "method": $ss2022_cipher,
      "password": $ss2022_password
    }
  else empty end),
  (if $argo_enabled == "1" and $argo_local_port != "" and $argo_uuid != "" and $argo_ws_path != "" then
    {
      "type": "vless",
      "tag": "argo-vless-ws-in",
      "listen": "127.0.0.1",
      "listen_port": ($argo_local_port | tonumber),
      "users": [
        {
          "name": "argo",
          "uuid": $argo_uuid
        }
      ],
      "transport": {
        "type": "ws",
        "path": $argo_ws_path
      }
    }
  else empty end)
] as $inbounds
| if ($inbounds | length) == 0 then
    error("no sing-box inbounds enabled")
  else
    {
      "log": {
        "level": "info",
        "timestamp": true
      },
      "inbounds": $inbounds,
      "outbounds": [
        {
          "type": "direct",
          "tag": "direct"
        },
        {
          "type": "block",
          "tag": "block"
        }
      ],
      "route": {
        "final": "direct"
      }
    }
  end
' > "$tmp_cfg"

  "$SING_BOX_BIN" check -c "$tmp_cfg"
  install -m 0600 "$tmp_cfg" "$SING_BOX_CFG"
  rm -f "$tmp_cfg"

  write_sing_box_service
  write_sing_box_service_tuning
  systemctl daemon-reload
  systemctl enable "$SING_BOX_SERVICE" >/dev/null 2>&1 || true
  systemctl restart "$SING_BOX_SERVICE"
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
  SUB_PATH="sub-$(openssl rand -hex 12)"
}

subscription_url() {
  if [[ -n "${DOMAIN:-}" && -n "${SUB_PORT:-}" && -n "${SUB_PATH:-}" ]]; then
    printf 'https://%s:%s/%s' "$DOMAIN" "$SUB_PORT" "$SUB_PATH"
  fi
}

anytls_uri() {
  local e_pass e_sni e_label
  e_pass="$(urlenc "$ANYTLS_PASSWORD")"
  e_sni="$(urlenc "$ANYTLS_TLS_SNI")"
  e_label="$(urlenc "$NODE_NAME_ANYTLS")"
  printf 'anytls://%s@%s:%s/?sni=%s&insecure=0#%s' \
    "$e_pass" "$ANYTLS_SERVER_ADDR" "$ANYTLS_PORT" "$e_sni" "$e_label"
}

ss2022_uri() {
  local e_label userinfo
  e_label="$(urlenc "$NODE_NAME_SS2022")"
  userinfo="$(printf '%s' "${SS2022_CIPHER}:${SS2022_PASSWORD}" | base64 -w 0 | tr '+/' '-_' | tr -d '=')"
  printf 'ss://%s@%s:%s#%s' "$userinfo" "$SS2022_SERVER_ADDR" "$SS2022_PORT" "$e_label"
}

argo_uri() {
  local e_host e_label e_path e_sni
  e_sni="$(urlenc "$ARGO_DOMAIN")"
  e_host="$(urlenc "$ARGO_DOMAIN")"
  e_path="$(urlenc "$ARGO_WS_PATH")"
  e_label="$(urlenc "$NODE_NAME_ARGO")"
  printf 'vless://%s@%s:443?encryption=none&security=tls&sni=%s&fp=%s&insecure=0&allowInsecure=0&type=ws&host=%s&path=%s#%s' \
    "$ARGO_UUID" "$ARGO_EDGE_SERVER" "$e_sni" "$ARGO_CLIENT_FINGERPRINT" "$e_host" "$e_path" "$e_label"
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

build_client_files() {
  local e_sni e_pbk e_sid e_spx e_label server_addr uri
  server_addr="$(preferred_direct_server_addr || printf '%s\n' "$DOMAIN")"
  e_sni="$(urlenc "$DOMAIN")"
  e_pbk="$(urlenc "$PUBLIC_KEY")"
  e_sid="$(urlenc "$SHORT_ID")"
  e_spx="$(urlenc "/")"
  e_label="$(urlenc "$NODE_NAME_VLESS")"

  cat > "$CLIENT_JSON" <<EOF
{
  "outbounds": [
    {
      "protocol": "vless",
      "settings": {
        "vnext": [
          {
            "address": "$server_addr",
            "port": 443,
            "users": [
              {
                "id": "$UUID",
                "encryption": "none"
              }
            ]
          }
        ]
      },
      "streamSettings": {
        "network": "tcp",
        "security": "reality",
        "realitySettings": {
          "fingerprint": "chrome",
          "serverName": "$DOMAIN",
          "publicKey": "$PUBLIC_KEY",
          "shortId": "$SHORT_ID",
          "spiderX": "/"
        }
      }
    }
  ]
}
EOF

  uri="vless://${UUID}@${server_addr}:443?encryption=none&security=reality&sni=${e_sni}&fp=chrome&pbk=${e_pbk}&sid=${e_sid}&type=tcp&headerType=none&spx=${e_spx}#${e_label}"

  cat > "$SHARE_TXT" <<EOF
domain: $DOMAIN
serverAddress: $server_addr
uuid: $UUID
publicKey: $PUBLIC_KEY
shortId: $SHORT_ID
transport: tcp
mode: $INSTALL_MODE
targetPort: $TARGET_PORT

=== VLESS URI ===
$uri

=== Client JSON ===
$CLIENT_JSON
EOF

  printf '%s\n' "$uri" > "$SUB_RAW_TXT"
  printf '%s\n' "$uri" | base64 -w 0 > "$SUB_B64_TXT"

  if command -v qrencode >/dev/null 2>&1; then
    printf '%s' "$uri" | qrencode -o "$NODE_QR_PNG" -t PNG -s 8 -m 2 >/dev/null 2>&1 || true
  fi
}

show_node_info() {
  if ! load_state; then
    red "未检测到安装记录"
    return
  fi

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
    ensure_argo_quick_service
    build_argo_share_files "0" || true
    save_state
  fi

  build_combined_subscription_files || true

  cyan "================ 节点信息 ================"

  if has_vless_install; then
    echo "[VLESS URL]"
    sed -n '/^=== VLESS URI ===$/ {n;p;}' "$SHARE_TXT"
    echo
  fi

  if has_hy2_install; then
    echo "[Hysteria2 URL]"
    sed -n '/^=== Hysteria2 URI ===$/ {n;p;}' "$HY2_SHARE_TXT"
    echo
  fi

  if has_anytls_install; then
    echo "[AnyTLS URL / mihomo YAML]"
    if [[ -f "$ANYTLS_SUB_RAW_TXT" ]]; then
      sed -n '1p' "$ANYTLS_SUB_RAW_TXT"
    fi
    echo
  fi

  if has_ss2022_install; then
    echo "[Shadowsocks-2022 URL]"
    if [[ -f "$SS2022_SUB_RAW_TXT" ]]; then
      sed -n '1p' "$SS2022_SUB_RAW_TXT"
    fi
    echo
  fi

  if has_argo_install; then
    echo "[Argo / Cloudflare Tunnel URL]"
    if [[ -f "$ARGO_SUB_RAW_TXT" ]]; then
      sed '/^[[:space:]]*$/d' "$ARGO_SUB_RAW_TXT"
    else
      yellow "暂未获取到 trycloudflare.com 域名，请查看 cloudflared 日志。"
    fi
    echo
  fi

  if has_subscription_service; then
    local sub_url
    sub_url="$(subscription_url)"
    echo "[智能订阅链接]"
    echo "$sub_url"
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

  if ! has_vless_install && ! has_hy2_install && ! has_anytls_install && ! has_ss2022_install && ! has_argo_install; then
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
  select_ss2022_cipher
  SS2022_PASSWORD="$(openssl rand -base64 "$(ss2022_key_bytes)")"
}

resolve_anytls_server_addr() {
  ANYTLS_SERVER_ADDR="$(preferred_direct_server_addr || printf '%s\n' "$DOMAIN")"
  ANYTLS_TLS_SNI="$DOMAIN"
}

resolve_ss2022_server_addr() {
  SS2022_SERVER_ADDR="$(preferred_direct_server_addr || printf '%s\n' "$DOMAIN")"
}

detect_mihomo_asset() {
  local arch tag release_json asset_arch exact_name asset_pattern asset names
  tag="$1"
  release_json="$2"
  arch="$(uname -m)"

  case "$arch" in
    x86_64|amd64)
      asset_arch="amd64"
      ;;
    aarch64|arm64)
      asset_arch="arm64"
      ;;
    armv7l|armv7)
      asset_arch="armv7"
      ;;
    armv6l|armv6)
      asset_arch="armv6"
      ;;
    armv5l|armv5)
      asset_arch="armv5"
      ;;
    i386|i686)
      asset_arch="386"
      ;;
    riscv64)
      asset_arch="riscv64"
      ;;
    *)
      red "mihomo 暂未适配当前 CPU 架构: $arch"
      return 1
      ;;
  esac

  exact_name="mihomo-linux-${asset_arch}-${tag}.gz"
  asset_pattern="^mihomo-linux-${asset_arch}(-[^.]+)?-${tag}\\.gz$"
  names="$(printf '%s' "$release_json" | jq -r '.assets[].name')"
  asset="$(printf '%s\n' "$names" | grep -Fx "$exact_name" | head -n 1 || true)"
  if [[ -z "$asset" ]]; then
    asset="$(printf '%s\n' "$names" | grep -E "$asset_pattern" | grep -Ev 'go[0-9]+|compatible|softfloat' | head -n 1 || true)"
  fi
  if [[ -z "$asset" ]]; then
    red "未找到 mihomo release 资产，匹配规则: ${asset_pattern}"
    return 1
  fi

  printf '%s' "$asset"
}

install_mihomo_binary() {
  install_sing_box
}

write_anytls_config() {
  write_sing_box_config
}

build_anytls_share_files() {
  local label
  resolve_anytls_server_addr
  label="$NODE_NAME_ANYTLS"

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
    - 223.5.5.5
    - 119.29.29.29
    - 1.1.1.1
  proxy-server-nameserver:
    - 223.5.5.5
    - 119.29.29.29
    - 1.1.1.1

proxies:
  - name: "${label}"
    type: anytls
    server: "${ANYTLS_SERVER_ADDR}"
    port: ${ANYTLS_PORT}
    password: "${ANYTLS_PASSWORD}"
    client-fingerprint: chrome
    udp: true
    sni: "${ANYTLS_TLS_SNI}"
    alpn:
      - h2
      - http/1.1
    skip-cert-verify: false

proxy-groups:
  - name: PROXY
    type: select
    proxies:
      - "${label}"
      - DIRECT

rules:
  - GEOIP,CN,DIRECT
  - MATCH,PROXY
EOF

  chmod 600 "$ANYTLS_CLIENT_YAML"

  cat > "$ANYTLS_SHARE_TXT" <<EOF
domain: $DOMAIN
serverAddress: ${ANYTLS_SERVER_ADDR}
serverPort: ${ANYTLS_PORT}
sni: ${ANYTLS_TLS_SNI}
password: ${ANYTLS_PASSWORD}
client: mihomo / Clash Meta compatible
uri: $(anytls_uri)
note: 需要放行 TCP ${ANYTLS_PORT}，域名应直连服务器 IP（Cloudflare DNS-only/灰云），不能走橙云代理。

=== AnyTLS mihomo Client YAML ===
$ANYTLS_CLIENT_YAML
EOF

  anytls_uri > "$ANYTLS_SUB_RAW_TXT"
  printf '\n' >> "$ANYTLS_SUB_RAW_TXT"
  base64 -w 0 < "$ANYTLS_SUB_RAW_TXT" > "$ANYTLS_SUB_B64_TXT"

  if command -v qrencode >/dev/null 2>&1; then
    qrencode -o "$ANYTLS_QR_PNG" -t PNG -s 8 -m 2 < "$ANYTLS_SUB_RAW_TXT" >/dev/null 2>&1 || true
  fi
}

install_anytls_core() {
  if ! cert_matches_domain || ! cert_is_currently_valid; then
    red "当前域名证书不可用，请先执行菜单 2 修复证书。"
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

install_anytls() {
  require_root

  if ! load_state; then
    red "请先完成菜单 1 的主安装，以便复用域名和证书。"
    return
  fi

  yellow "将为当前域名 ${DOMAIN} 安装/重装 AnyTLS（sing-box 服务端核心，随机高位 TCP 端口）"
  backup_existing_files
  arm_auto_rollback
  install_packages
  install_anytls_core
  save_state
  install_subscription_service || refresh_subscription_service
  save_state
  disarm_auto_rollback

  green "AnyTLS 安装完成"
  echo
  show_anytls_node_info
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
  local label
  resolve_ss2022_server_addr
  label="$NODE_NAME_SS2022"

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
  - name: "${label}"
    type: ss
    server: "${SS2022_SERVER_ADDR}"
    port: ${SS2022_PORT}
    cipher: "${SS2022_CIPHER}"
    password: "${SS2022_PASSWORD}"
    udp: true
    tfo: true
    ip-version: ipv4-prefer

proxy-groups:
  - name: PROXY
    type: select
    proxies:
      - "${label}"
      - DIRECT

rules:
  - GEOIP,CN,DIRECT
  - MATCH,PROXY
EOF

  chmod 600 "$SS2022_CLIENT_YAML"

  cat > "$SS2022_SHARE_TXT" <<EOF
domain: $DOMAIN
serverAddress: ${SS2022_SERVER_ADDR}
serverPort: ${SS2022_PORT}
cipher: ${SS2022_CIPHER}
password: ${SS2022_PASSWORD}
client: mihomo / Clash Meta compatible
uri: $(ss2022_uri)
note: 需要放行 TCP/UDP ${SS2022_PORT}，域名应直连服务器 IP（Cloudflare DNS-only/灰云），不能走橙云代理。

=== Shadowsocks-2022 URI ===
$(ss2022_uri)

=== Shadowsocks-2022 mihomo Client YAML ===
$SS2022_CLIENT_YAML
EOF

  ss2022_uri > "$SS2022_SUB_RAW_TXT"
  printf '\n' >> "$SS2022_SUB_RAW_TXT"
  base64 -w 0 < "$SS2022_SUB_RAW_TXT" > "$SS2022_SUB_B64_TXT"

  if command -v qrencode >/dev/null 2>&1; then
    qrencode -o "$SS2022_QR_PNG" -t PNG -s 8 -m 2 < "$SS2022_SUB_RAW_TXT" >/dev/null 2>&1 || true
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

install_ss2022() {
  require_root

  if ! load_state; then
    red "请先完成菜单 1 的主安装，以便写入域名和订阅服务。"
    return
  fi

  yellow "将为当前域名 ${DOMAIN} 安装/重装 Shadowsocks-2022（sing-box 服务端核心，随机高位 TCP/UDP 端口）"
  backup_existing_files
  arm_auto_rollback
  install_packages
  install_ss2022_core
  save_state
  install_subscription_service || refresh_subscription_service
  save_state
  disarm_auto_rollback

  green "Shadowsocks-2022 安装完成"
  echo
  show_ss2022_node_info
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
  local e_auth e_label e_obfs_pass e_sni nohop_uri uri pin_sha256 pubkey_pin_sha256
  resolve_hy2_server_addr
  pin_sha256="$(calc_cert_pin_sha256)"
  pubkey_pin_sha256="$(calc_cert_public_key_pin_sha256)"
  e_auth="$(urlenc "$HY2_PASSWORD")"
  e_sni="$(urlenc "$HY2_TLS_SNI")"
  e_label="$(urlenc "$NODE_NAME_HY2")"
  uri="hysteria2://${e_auth}@${HY2_SERVER_ADDR}:${HY2_PORT},${HY2_PORT_RANGE}/?insecure=1&sni=${e_sni}&alpn=h3"
  nohop_uri="hysteria2://${e_auth}@${HY2_SERVER_ADDR}:${HY2_PORT}/?insecure=1&sni=${e_sni}&alpn=h3"
  if [[ "${HY2_OBFS_ENABLED:-0}" == "1" ]]; then
    e_obfs_pass="$(urlenc "$HY2_OBFS_PASSWORD")"
    uri="${uri}&obfs=salamander&obfs-password=${e_obfs_pass}"
    nohop_uri="${nohop_uri}&obfs=salamander&obfs-password=${e_obfs_pass}"
  fi
  uri="${uri}#${e_label}"
  nohop_uri="${nohop_uri}#${e_label}"

  cat > "$HY2_CLIENT_YAML" <<EOF
server: ${HY2_SERVER_ADDR}:${HY2_PORT},${HY2_PORT_RANGE}
auth: ${HY2_PASSWORD}
bandwidth:
  up: ${HY2_CLIENT_UP_MBPS} mbps
  down: ${HY2_CLIENT_DOWN_MBPS} mbps
tls:
  sni: ${HY2_TLS_SNI}
  insecure: true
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
server: ${HY2_SERVER_ADDR}:${HY2_PORT},${HY2_PORT_RANGE}
auth: ${HY2_PASSWORD}
bandwidth:
  up: ${HY2_CLIENT_UP_MBPS} mbps
  down: ${HY2_CLIENT_DOWN_MBPS} mbps
tls:
  sni: ${HY2_TLS_SNI}
  insecure: true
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

  cat > "$HY2_CLIENT_SINGBOX_JSON" <<EOF
{
  "outbounds": [
    {
      "type": "hysteria2",
      "tag": "hy2-out",
      "server": "${HY2_SERVER_ADDR}",
      "server_port": ${HY2_PORT},
      "server_ports": [
        "${HY2_PORT_RANGE}"
      ],
      "password": "${HY2_PASSWORD}",
      "up_mbps": ${HY2_CLIENT_UP_MBPS},
      "down_mbps": ${HY2_CLIENT_DOWN_MBPS},
      "tls": {
        "enabled": true,
        "server_name": "${HY2_TLS_SNI}",
        "insecure": true,
        "alpn": [
          "h3"
        ]
      }$( if [[ "${HY2_OBFS_ENABLED:-0}" == "1" ]]; then cat <<JSON
,
      "obfs": {
        "type": "salamander",
        "password": "${HY2_OBFS_PASSWORD}"
      }
JSON
fi )
    }
  ]
}
EOF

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
tlsInsecure: true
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

  if command -v qrencode >/dev/null 2>&1; then
    printf '%s' "$nohop_uri" | qrencode -o "$HY2_QR_PNG" -t PNG -s 8 -m 2 >/dev/null 2>&1 || true
  fi
}

write_uri_subscription_raw() {
  local out_file="$1"

  : > "$out_file"

  if has_vless_install; then
    build_client_files
    if [[ -f "$SUB_RAW_TXT" ]]; then
      sed '/^[[:space:]]*$/d' "$SUB_RAW_TXT" >> "$out_file"
    fi
  fi

  if has_hy2_install; then
    build_hysteria2_share_files
    if [[ -f "$HY2_SUB_RAW_TXT" ]]; then
      sed '/^[[:space:]]*$/d' "$HY2_SUB_RAW_TXT" >> "$out_file"
    fi
  fi

  if has_anytls_install; then
    build_anytls_share_files
    if [[ -f "$ANYTLS_SUB_RAW_TXT" ]]; then
      sed '/^[[:space:]]*$/d' "$ANYTLS_SUB_RAW_TXT" >> "$out_file"
    else
      anytls_uri >> "$out_file"
      printf '\n' >> "$out_file"
    fi
  fi

  if has_ss2022_install; then
    build_ss2022_share_files
    if [[ -f "$SS2022_SUB_RAW_TXT" ]]; then
      sed '/^[[:space:]]*$/d' "$SS2022_SUB_RAW_TXT" >> "$out_file"
    else
      ss2022_uri >> "$out_file"
      printf '\n' >> "$out_file"
    fi
  fi

  if has_argo_install; then
    ensure_argo_quick_service
    resolve_argo_domain "0" || true
    if [[ -n "${ARGO_DOMAIN:-}" ]]; then
      build_argo_share_files "0" || true
      if [[ -f "$ARGO_SUB_RAW_TXT" ]]; then
        sed '/^[[:space:]]*$/d' "$ARGO_SUB_RAW_TXT" >> "$out_file"
      else
        argo_uri >> "$out_file"
        printf '\n' >> "$out_file"
      fi
    fi
  fi

  [[ -s "$out_file" ]]
}

write_shadowrocket_subscription_raw() {
  local out_file="$1"

  : > "$out_file"

  # AnyTLS is intentionally excluded: it is a mihomo/Clash Meta protocol, not a
  # reliable Shadowrocket target. Keep the iOS feed to protocols it can use.
  if has_argo_install; then
    ensure_argo_quick_service
    resolve_argo_domain "0" || true
    if [[ -n "${ARGO_DOMAIN:-}" ]]; then
      build_argo_share_files "0" || true
      if [[ -f "$ARGO_SUB_RAW_TXT" ]]; then
        sed '/^[[:space:]]*$/d' "$ARGO_SUB_RAW_TXT" >> "$out_file"
      else
        argo_uri >> "$out_file"
        printf '\n' >> "$out_file"
      fi
    fi
  fi

  if has_vless_install; then
    build_client_files
  fi
  if has_vless_install && [[ -f "$SUB_RAW_TXT" ]]; then
    sed '/^[[:space:]]*$/d' "$SUB_RAW_TXT" >> "$out_file"
  fi

  if has_hy2_install; then
    build_hysteria2_share_files
  fi
  if has_hy2_install && [[ -f "$HY2_SUB_RAW_TXT" ]]; then
    sed '/^[[:space:]]*$/d' "$HY2_SUB_RAW_TXT" >> "$out_file"
  fi

  if has_ss2022_install; then
    build_ss2022_share_files
  fi
  if has_ss2022_install && [[ -f "$SS2022_SUB_RAW_TXT" ]]; then
    sed '/^[[:space:]]*$/d' "$SS2022_SUB_RAW_TXT" >> "$out_file"
  fi

  [[ -s "$out_file" ]]
}

append_clash_proxy_names() {
  local name
  for name in "$@"; do
    printf '      - %s\n' "$(yaml_quote "$name")" >> "$SUB_CLASH_YAML"
  done
}

append_clash_stable_proxy_names() {
  local name
  for name in "$@"; do
    printf '      - %s\n' "$(yaml_quote "$name")" >> "$SUB_CLASH_STABLE_YAML"
  done
}

build_subscription_clash_yaml() {
  local proxies=()
  local name

  mkdir -p "$SUBSCRIPTION_DIR"

  cat > "$SUB_CLASH_YAML" <<EOF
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
    - 223.5.5.5
    - 119.29.29.29
    - 1.1.1.1
  proxy-server-nameserver:
    - 223.5.5.5
    - 119.29.29.29
    - 1.1.1.1

proxies:
EOF

  if has_vless_install; then
    name="$NODE_NAME_VLESS"
    proxies+=("$name")
    cat >> "$SUB_CLASH_YAML" <<EOF
  - name: $(yaml_quote "$name")
    type: vless
    server: $(yaml_quote "$DOMAIN")
    port: 443
    uuid: $(yaml_quote "$UUID")
    encryption: ""
    network: tcp
    tls: true
    udp: true
    ip-version: ipv4-prefer
    packet-encoding: xudp
    servername: $(yaml_quote "$DOMAIN")
    client-fingerprint: chrome
    reality-opts:
      public-key: $(yaml_quote "$PUBLIC_KEY")
      short-id: $(yaml_quote "$SHORT_ID")
EOF
  fi

  if has_hy2_install; then
    name="$NODE_NAME_HY2"
    proxies+=("$name")
    cat >> "$SUB_CLASH_YAML" <<EOF
  - name: $(yaml_quote "$name")
    type: hysteria2
    server: $(yaml_quote "$HY2_SERVER_ADDR")
    port: ${HY2_PORT}
EOF
    cat >> "$SUB_CLASH_YAML" <<EOF
    password: $(yaml_quote "$HY2_PASSWORD")
    up: $(yaml_quote "${HY2_CLIENT_UP_MBPS} Mbps")
    down: $(yaml_quote "${HY2_CLIENT_DOWN_MBPS} Mbps")
    sni: $(yaml_quote "$HY2_TLS_SNI")
    skip-cert-verify: true
    udp: true
    ip-version: ipv4-prefer
    alpn:
      - h3
EOF
    if [[ "${HY2_OBFS_ENABLED:-0}" == "1" ]]; then
      cat >> "$SUB_CLASH_YAML" <<EOF
    obfs: salamander
    obfs-password: $(yaml_quote "$HY2_OBFS_PASSWORD")
EOF
    fi
  fi

  if has_anytls_install; then
    name="$NODE_NAME_ANYTLS"
    proxies+=("$name")
    cat >> "$SUB_CLASH_YAML" <<EOF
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
    cat >> "$SUB_CLASH_YAML" <<EOF
  - name: $(yaml_quote "$name")
    type: ss
    server: $(yaml_quote "$SS2022_SERVER_ADDR")
    port: ${SS2022_PORT}
    cipher: $(yaml_quote "$SS2022_CIPHER")
    password: $(yaml_quote "$SS2022_PASSWORD")
    udp: true
    tfo: true
    ip-version: ipv4-prefer
EOF
  fi

  if has_argo_install; then
    ensure_argo_quick_service
    resolve_argo_domain "0" || true
    if [[ -n "${ARGO_DOMAIN:-}" ]]; then
      name="$NODE_NAME_ARGO"
      proxies+=("$name")
      cat >> "$SUB_CLASH_YAML" <<EOF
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
    servername: $(yaml_quote "$ARGO_DOMAIN")
    client-fingerprint: $(yaml_quote "$ARGO_CLIENT_FINGERPRINT")
    skip-cert-verify: false
    ws-opts:
      path: $(yaml_quote "$ARGO_WS_PATH")
      headers:
        Host: $(yaml_quote "$ARGO_DOMAIN")
EOF
    fi
  fi

  if [[ "${#proxies[@]}" -eq 0 ]]; then
    rm -f "$SUB_CLASH_YAML"
    return 1
  fi

  cat >> "$SUB_CLASH_YAML" <<EOF

proxy-groups:
  - name: PROXY
    type: select
    proxies:
EOF
  append_clash_proxy_names "${proxies[@]}"
  cat >> "$SUB_CLASH_YAML" <<EOF
      - DIRECT

rules:
  - GEOIP,CN,DIRECT
  - MATCH,PROXY
EOF
}

build_subscription_clash_stable_yaml() {
  local proxies=()
  local name

  mkdir -p "$SUBSCRIPTION_DIR"
  rm -f "$SUB_CLASH_STABLE_YAML"

  cat > "$SUB_CLASH_STABLE_YAML" <<EOF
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
    - 223.5.5.5
    - 119.29.29.29
    - 1.1.1.1
  proxy-server-nameserver:
    - 223.5.5.5
    - 119.29.29.29
    - 1.1.1.1

proxies:
EOF

  if has_argo_install; then
    ensure_argo_quick_service
    resolve_argo_domain "0" || true
    if [[ -n "${ARGO_DOMAIN:-}" ]]; then
      name="$NODE_NAME_ARGO"
      proxies+=("$name")
      cat >> "$SUB_CLASH_STABLE_YAML" <<EOF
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
    servername: $(yaml_quote "$ARGO_DOMAIN")
    client-fingerprint: $(yaml_quote "$ARGO_CLIENT_FINGERPRINT")
    skip-cert-verify: false
    ws-opts:
      path: $(yaml_quote "$ARGO_WS_PATH")
      headers:
        Host: $(yaml_quote "$ARGO_DOMAIN")
EOF
    fi
  fi

  if [[ "${#proxies[@]}" -eq 0 ]]; then
    rm -f "$SUB_CLASH_STABLE_YAML"
    return 1
  fi

  cat >> "$SUB_CLASH_STABLE_YAML" <<EOF

proxy-groups:
  - name: PROXY
    type: select
    proxies:
EOF
  append_clash_stable_proxy_names "${proxies[@]}"
  cat >> "$SUB_CLASH_STABLE_YAML" <<EOF
      - DIRECT

rules:
  - GEOIP,CN,DIRECT
  - MATCH,PROXY
EOF
}

build_subscription_index_html() {
  local url
  url="$(subscription_url)"

  cat > "$SUB_INDEX_HTML" <<EOF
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
    <p>主订阅链接会按客户端 User-Agent 自动返回 Clash / mihomo 全量 YAML、通用 Base64 URI 或浏览器页面。</p>
    <p><code>${url}</code></p>
    <a href="${url}?target=clash">Clash / mihomo Full YAML</a>
    <a href="${url}?target=clash-stable">Clash Stable / Argo Only</a>
    <a href="${url}?target=mihomo">mihomo Full YAML</a>
    <a href="${url}?target=shadowrocket">Shadowrocket Stable Base64</a>
    <a href="${url}?target=shadowrocket-full">Shadowrocket Full Base64</a>
    <a href="${url}?target=v2rayn">v2rayN / Base64 URI</a>
    <a href="${url}?target=raw">Raw URI</a>
  </main>
</body>
</html>
EOF
}

write_subscription_server_script() {
  cat > "$SUB_SERVER_SCRIPT" <<'PY'
#!/usr/bin/env python3
import argparse
import http.server
import pathlib
import socket
import subprocess
import ssl
import threading
import time
import urllib.parse


TARGETS = {
    "clash": ("clash.yaml", "text/yaml; charset=utf-8"),
    "clash-verge": ("clash.yaml", "text/yaml; charset=utf-8"),
    "clash-compatible": ("clash.yaml", "text/yaml; charset=utf-8"),
    "clash-full": ("clash.yaml", "text/yaml; charset=utf-8"),
    "mihomo": ("clash.yaml", "text/yaml; charset=utf-8"),
    "stash": ("clash.yaml", "text/yaml; charset=utf-8"),
    "stable": ("clash-stable.yaml", "text/yaml; charset=utf-8"),
    "clash-stable": ("clash-stable.yaml", "text/yaml; charset=utf-8"),
    "mihomo-stable": ("clash-stable.yaml", "text/yaml; charset=utf-8"),
    "raw": ("raw.txt", "text/plain; charset=utf-8"),
    "base64": ("base64.txt", "text/plain; charset=utf-8"),
    "v2rayn": ("base64.txt", "text/plain; charset=utf-8"),
    "shadowrocket": ("shadowrocket-base64.txt", "text/plain; charset=utf-8"),
    "shadowrocket-full": ("base64.txt", "text/plain; charset=utf-8"),
    "html": ("index.html", "text/html; charset=utf-8"),
}

MIHOMO_UA = ("mihomo", "meta")
CLASH_UA = ("clash", "stash", "verge", "flclash")
SHADOWROCKET_UA = ("shadowrocket",)
BASE64_UA = ("v2ray", "v2rayn", "streisand", "nekobox", "hiddify")
BROWSER_UA = ("mozilla", "chrome", "safari", "firefox", "edge", "edg/", "opera")


class DualStackThreadingHTTPServer(http.server.ThreadingHTTPServer):
    address_family = socket.AF_INET6

    def server_bind(self):
        if hasattr(socket, "IPV6_V6ONLY"):
            try:
                self.socket.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 0)
            except OSError:
                pass
        super().server_bind()


class SubscriptionHandler(http.server.BaseHTTPRequestHandler):
    root = pathlib.Path(".")
    sub_path = ""
    refresh_script = ""
    refresh_ttl = 10
    last_refresh = 0.0
    refresh_lock = threading.Lock()

    def log_message(self, fmt, *args):
        return

    def do_GET(self):
        parsed = urllib.parse.urlsplit(self.path)
        normalized_path = parsed.path.strip("/")
        if normalized_path != self.sub_path:
            self.send_error(404)
            return

        self.refresh_payload()

        query = urllib.parse.parse_qs(parsed.query)
        target = (query.get("target", [""])[0] or "").lower()
        if not target:
            target = self.detect_target()

        filename, content_type = TARGETS.get(target, TARGETS["base64"])
        file_path = self.root / filename
        if target in ("clash", "clash-verge", "clash-compatible") and not file_path.is_file():
            filename, content_type = TARGETS["clash-full"]
            file_path = self.root / filename
        if not file_path.is_file():
            self.send_error(404)
            return

        data = file_path.read_bytes()
        self.send_response(200)
        self.send_header("Content-Type", content_type)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def refresh_payload(self):
        if not self.refresh_script:
            return

        now = time.monotonic()
        with self.refresh_lock:
            if now - self.last_refresh < self.refresh_ttl:
                return
            self.last_refresh = now
            try:
                subprocess.run(
                    ["/bin/bash", self.refresh_script, "--refresh-argo-subscription", "request"],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    timeout=10,
                    check=False,
                )
            except Exception:
                return

    def detect_target(self):
        ua = self.headers.get("User-Agent", "").lower()
        if any(item in ua for item in MIHOMO_UA):
            return "mihomo"
        if any(item in ua for item in CLASH_UA):
            return "clash"
        if any(item in ua for item in SHADOWROCKET_UA):
            return "shadowrocket"
        if any(item in ua for item in BASE64_UA):
            return "base64"
        if any(item in ua for item in BROWSER_UA):
            return "html"
        return "base64"


def make_http_server(host, port):
    if ":" in host:
        try:
            return DualStackThreadingHTTPServer((host, port), SubscriptionHandler)
        except OSError:
            if host == "::":
                return http.server.ThreadingHTTPServer(("0.0.0.0", port), SubscriptionHandler)
            raise
    return http.server.ThreadingHTTPServer((host, port), SubscriptionHandler)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--host", default="::")
    parser.add_argument("--port", type=int, required=True)
    parser.add_argument("--path", required=True)
    parser.add_argument("--dir", required=True)
    parser.add_argument("--cert", required=True)
    parser.add_argument("--key", required=True)
    parser.add_argument("--refresh-script", default="")
    parser.add_argument("--refresh-ttl", type=int, default=10)
    args = parser.parse_args()

    SubscriptionHandler.root = pathlib.Path(args.dir)
    SubscriptionHandler.sub_path = args.path.strip("/")
    SubscriptionHandler.refresh_script = args.refresh_script
    SubscriptionHandler.refresh_ttl = max(args.refresh_ttl, 0)

    httpd = make_http_server(args.host, args.port)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(args.cert, args.key)
    httpd.socket = context.wrap_socket(httpd.socket, server_side=True)
    httpd.serve_forever()


if __name__ == "__main__":
    main()
PY
  chmod 0755 "$SUB_SERVER_SCRIPT"
}

write_subscription_service() {
  local argo_after="" argo_prestart="" argo_wants="" refresh_args=""

  if has_argo_install; then
    install_self_script || true
    argo_after=" ${ARGO_SERVICE}"
    argo_wants=" ${ARGO_SERVICE}"
    argo_prestart="ExecStartPre=-/bin/bash ${INSTALL_SCRIPT} --refresh-argo-subscription request"
    refresh_args=" --refresh-script ${INSTALL_SCRIPT} --refresh-ttl 15"
  fi

  cat > "/etc/systemd/system/${SUB_SERVICE}" <<EOF
[Unit]
Description=${APP_NAME} smart subscription service
After=network-online.target${argo_after}
Wants=network-online.target${argo_wants}

[Service]
Type=simple
${argo_prestart}
ExecStart=/usr/bin/python3 ${SUB_SERVER_SCRIPT} --host :: --port ${SUB_PORT} --path ${SUB_PATH} --dir ${SUBSCRIPTION_DIR} --cert ${SSL_DIR}/fullchain.cer --key ${SSL_DIR}/private.key${refresh_args}
Restart=on-failure
RestartSec=5s

[Install]
WantedBy=multi-user.target
EOF
}

build_subscription_payload_files() {
  mkdir -p "$SUBSCRIPTION_DIR"

  if ! write_uri_subscription_raw "$SUB_URI_RAW_TXT"; then
    rm -f "$SUB_URI_RAW_TXT" "$SUB_URI_B64_TXT" "$SUB_SHADOWROCKET_RAW_TXT" "$SUB_SHADOWROCKET_B64_TXT" "$SUB_CLASH_YAML" "$SUB_INDEX_HTML"
    return 1
  fi

  base64 -w 0 < "$SUB_URI_RAW_TXT" > "$SUB_URI_B64_TXT"
  if write_shadowrocket_subscription_raw "$SUB_SHADOWROCKET_RAW_TXT"; then
    base64 -w 0 < "$SUB_SHADOWROCKET_RAW_TXT" > "$SUB_SHADOWROCKET_B64_TXT"
  else
    rm -f "$SUB_SHADOWROCKET_RAW_TXT" "$SUB_SHADOWROCKET_B64_TXT"
  fi
  build_subscription_clash_yaml
  build_subscription_clash_stable_yaml || true
  build_subscription_index_html
}

install_subscription_service() {
  if ! cert_matches_domain || ! cert_is_currently_valid; then
    yellow "订阅服务需要可用域名证书，已跳过 HTTPS 订阅服务。"
    return 1
  fi

  systemctl stop "$SUB_SERVICE" >/dev/null 2>&1 || true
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
    return 1
  fi
  write_subscription_server_script
  write_subscription_service
  systemctl daemon-reload
  systemctl enable "$SUB_SERVICE" >/dev/null 2>&1 || true
  systemctl restart "$SUB_SERVICE"
}

refresh_subscription_service() {
  if ! has_subscription_service; then
    build_combined_subscription_files || true
    return 0
  fi

  if build_subscription_payload_files; then
    write_subscription_server_script
    write_subscription_service
    systemctl daemon-reload
    systemctl enable "$SUB_SERVICE" >/dev/null 2>&1 || true
    systemctl restart "$SUB_SERVICE" >/dev/null 2>&1 || true
    build_combined_subscription_files || true
  else
    yellow "已无可用节点，关闭智能订阅服务。"
    systemctl disable --now "$SUB_SERVICE" >/dev/null 2>&1 || true
    rm -rf "$SUBSCRIPTION_DIR"
    SUB_ENABLED="0"
    SUB_PORT=""
    SUB_PATH=""
    save_state
    build_combined_subscription_files || true
  fi
}

detect_cloudflared_asset() {
  local arch release_json asset names
  release_json="$1"
  arch="$(uname -m)"

  case "$arch" in
    x86_64|amd64)
      asset="cloudflared-linux-amd64"
      ;;
    aarch64|arm64)
      asset="cloudflared-linux-arm64"
      ;;
    armv7l|armv7|armv6l|armv6)
      asset="cloudflared-linux-arm"
      ;;
    i386|i686)
      asset="cloudflared-linux-386"
      ;;
    *)
      red "cloudflared 暂未适配当前 CPU 架构: $arch"
      return 1
      ;;
  esac

  names="$(printf '%s' "$release_json" | jq -r '.assets[].name')"
  if ! printf '%s\n' "$names" | grep -Fxq "$asset"; then
    red "未找到 cloudflared release 资产: ${asset}"
    return 1
  fi

  printf '%s' "$asset"
}

install_cloudflared_binary() {
  local tag asset tmp_dir url release_json

  if [[ -x "$CLOUDFLARED_BIN" ]]; then
    "$CLOUDFLARED_BIN" version | head -n 1 || true
    return 0
  fi

  release_json="$(github_api_json "$CLOUDFLARED_GITHUB_API" "cloudflared release API")" || return 1
  tag="$(printf '%s' "$release_json" | jq -r '.tag_name // empty')"
  if [[ -z "$tag" || "$tag" == "null" ]]; then
    red "无法获取 cloudflared 最新版本"
    return 1
  fi

  asset="$(detect_cloudflared_asset "$release_json")"
  tmp_dir="$(mktemp -d)"
  url="https://github.com/cloudflare/cloudflared/releases/download/${tag}/${asset}"

  yellow "正在下载 cloudflared ${tag}: ${asset}"
  curl_fsSL "$url" -o "${tmp_dir}/cloudflared"
  install -m 0755 "${tmp_dir}/cloudflared" "$CLOUDFLARED_BIN"
  rm -rf "$tmp_dir"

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
  ARGO_PROTOCOL="http2"
  ARGO_EDGE_IP_VERSION="${ARGO_EDGE_IP_VERSION:-auto}"
}

prompt_argo_tunnel_config() {
  local choice token

  normalize_argo_tunnel_state

  echo
  echo "Argo 隧道模式："
  echo "1) Cloudflare Named Tunnel（固定域名，推荐）"
  echo "2) Quick Tunnel（免账号，trycloudflare.com 重启可能变化）"
  read -r -p "请选择 [默认: 1]: " choice
  choice="${choice:-1}"

  case "$choice" in
    2)
      ARGO_TUNNEL_MODE="quick"
      ARGO_FIXED_DOMAIN=""
      ARGO_TUNNEL_TOKEN=""
      ARGO_DOMAIN=""
      return 0
      ;;
    1|"")
      ARGO_TUNNEL_MODE="named"
      ;;
    *)
      yellow "无效选项，按固定 Named Tunnel 处理。"
      ARGO_TUNNEL_MODE="named"
      ;;
  esac

  ARGO_FIXED_DOMAIN="$(normalize_argo_host "$DOMAIN")"
  if [[ -z "$ARGO_FIXED_DOMAIN" ]]; then
    red "固定 Argo 域名为空，请先输入有效域名。"
    return 1
  fi
  ARGO_DOMAIN="$ARGO_FIXED_DOMAIN"

  if [[ -z "${ARGO_LOCAL_PORT:-}" ]]; then
    pick_argo_local_port "$ARGO_NAMED_DEFAULT_LOCAL_PORT"
  fi

  echo
  yellow "固定 Argo 将直接使用开头输入的域名：${ARGO_FIXED_DOMAIN}"
  yellow "请在 Cloudflare Zero Trust 的 Tunnel 里添加 Public Hostname：${ARGO_FIXED_DOMAIN}"
  yellow "Public Hostname 的 Service 填：http://localhost:${ARGO_LOCAL_PORT}"

  if [[ -n "${ARGO_TUNNEL_TOKEN:-}" ]]; then
    read -r -s -p "Cloudflare Tunnel Token [已保存，回车沿用]: " token
    echo
    token="${token:-$ARGO_TUNNEL_TOKEN}"
  else
    read -r -s -p "Cloudflare Tunnel Token: " token
    echo
  fi
  if [[ -z "$token" ]]; then
    red "固定 Named Tunnel 必须填写 Cloudflare Tunnel Token。"
    return 1
  fi

  ARGO_TUNNEL_TOKEN="$token"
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
  local attempts="${3:-45}" host="${1:-}" i port="${2:-}"

  [[ -n "$host" && -n "$port" ]] || return 1

  for i in $(seq 1 "$attempts"); do
    if timeout 1 bash -c ':</dev/tcp/"$1"/"$2"' _ "$host" "$port" >/dev/null 2>&1; then
      return 0
    fi
    sleep 1
  done

  return 1
}

write_argo_service() {
  local description edge_arg="" exec_start
  normalize_argo_tuning
  normalize_argo_tunnel_state
  mkdir -p "$STATE_DIR"
  rm -f "${STATE_DIR}/argo.env"
  install_self_script || true

  if [[ "${ARGO_EDGE_IP_VERSION:-auto}" != "auto" ]]; then
    edge_arg=" --edge-ip-version ${ARGO_EDGE_IP_VERSION}"
  fi

  if argo_is_named_tunnel; then
    description="${APP_NAME} Cloudflare Named Tunnel"
    exec_start="${CLOUDFLARED_BIN} tunnel --no-autoupdate --protocol ${ARGO_PROTOCOL:-http2}${edge_arg} --logfile ${ARGO_BOOT_LOG} --loglevel info run --token ${ARGO_TUNNEL_TOKEN}"
  else
    description="${APP_NAME} Cloudflare Quick Tunnel"
    exec_start="${CLOUDFLARED_BIN} tunnel --no-autoupdate --protocol ${ARGO_PROTOCOL:-http2}${edge_arg} --logfile ${ARGO_BOOT_LOG} --loglevel info --url http://127.0.0.1:${ARGO_LOCAL_PORT}"
  fi

  cat > "/etc/systemd/system/${ARGO_SERVICE}" <<EOF
[Unit]
Description=${description}
After=network-online.target ${SING_BOX_SERVICE}
Wants=network-online.target ${SING_BOX_SERVICE}

[Service]
Type=simple
TimeoutStartSec=180s
ExecStartPre=/bin/mkdir -p ${STATE_DIR}
ExecStartPre=/bin/rm -f ${ARGO_BOOT_LOG}
ExecStartPre=-/bin/bash ${INSTALL_SCRIPT} --wait-tcp 127.0.0.1 ${ARGO_LOCAL_PORT} 45
ExecStart=${exec_start}
ExecStartPost=-/bin/systemctl --no-block start ${ARGO_REFRESH_SERVICE}
Restart=always
RestartSec=5s

[Install]
WantedBy=multi-user.target
EOF

  write_argo_refresh_units
}

write_argo_refresh_units() {
  install_self_script || true

  cat > "/etc/systemd/system/${ARGO_REFRESH_SERVICE}" <<EOF
[Unit]
Description=${APP_NAME} refresh Argo domain and subscription
After=network-online.target ${SING_BOX_SERVICE} ${ARGO_SERVICE}
Wants=network-online.target ${ARGO_SERVICE}

[Service]
Type=oneshot
TimeoutStartSec=240s
ExecStart=/bin/bash ${INSTALL_SCRIPT} --refresh-argo-subscription systemd

[Install]
WantedBy=multi-user.target
EOF

  cat > "/etc/systemd/system/${ARGO_REFRESH_TIMER}" <<EOF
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

  cat > "/etc/systemd/system/${ARGO_REFRESH_PATH}" <<EOF
[Unit]
Description=${APP_NAME} refresh Argo subscription when cloudflared log changes

[Path]
PathExists=${ARGO_BOOT_LOG}
PathModified=${ARGO_BOOT_LOG}
Unit=${ARGO_REFRESH_SERVICE}

[Install]
WantedBy=multi-user.target
EOF
}

enable_argo_refresh_automation() {
  systemctl enable "$ARGO_REFRESH_SERVICE" "$ARGO_REFRESH_TIMER" "$ARGO_REFRESH_PATH" >/dev/null 2>&1 || true
  systemctl restart "$ARGO_REFRESH_TIMER" "$ARGO_REFRESH_PATH" >/dev/null 2>&1 || true
}

argo_service_needs_rewrite() {
  local service_file="/etc/systemd/system/${ARGO_SERVICE}"

  normalize_argo_tunnel_state
  [[ -f "$service_file" ]] || return 0
  systemctl is-active --quiet "$ARGO_SERVICE" || return 0
  if argo_is_named_tunnel; then
    grep -Fq -- " run --token " "$service_file" || return 0
    grep -Fq -- "--url http://127.0.0.1:" "$service_file" && return 0
  else
    grep -Fq -- "--url http://127.0.0.1:${ARGO_LOCAL_PORT}" "$service_file" || return 0
  fi
  grep -Fq -- "--protocol ${ARGO_PROTOCOL:-http2}" "$service_file" || return 0
  grep -Fq -- "--logfile ${ARGO_BOOT_LOG}" "$service_file" || return 0
  grep -Fq -- "--wait-tcp 127.0.0.1 ${ARGO_LOCAL_PORT} 45" "$service_file" || return 0
  grep -Fq -- "systemctl --no-block start ${ARGO_REFRESH_SERVICE}" "$service_file" || return 0
  [[ -f "/etc/systemd/system/${ARGO_REFRESH_SERVICE}" ]] || return 0
  [[ -f "/etc/systemd/system/${ARGO_REFRESH_TIMER}" ]] || return 0
  [[ -f "/etc/systemd/system/${ARGO_REFRESH_PATH}" ]] || return 0
  if [[ "${ARGO_EDGE_IP_VERSION:-auto}" != "auto" ]]; then
    grep -Fq -- "--edge-ip-version ${ARGO_EDGE_IP_VERSION}" "$service_file" || return 0
  fi
  return 1
}

ensure_argo_quick_service() {
  if [[ "${ARGO_SKIP_SERVICE_ENSURE:-0}" == "1" ]]; then
    return 0
  fi

  if [[ "$(systemctl is-active "$ARGO_SERVICE" 2>/dev/null || true)" == "activating" ]]; then
    return 0
  fi

  if argo_service_needs_rewrite; then
    yellow "检测到 Argo 服务配置需要刷新，正在重写 systemd 单元。"
    write_argo_service
    systemctl daemon-reload
    systemctl enable "$ARGO_SERVICE" >/dev/null 2>&1 || true
    enable_argo_refresh_automation
    systemctl restart "$ARGO_SERVICE"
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
  found="$(journalctl "$@" --no-pager 2>/dev/null | extract_argo_domain_from_text || true)"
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
  local active_since found i invocation_id max_attempts="${1:-20}"

  if argo_is_named_tunnel; then
    ARGO_DOMAIN="$ARGO_FIXED_DOMAIN"
    return 0
  fi

  invocation_id="$(systemctl show -p InvocationID --value "$ARGO_SERVICE" 2>/dev/null || true)"
  active_since="$(systemctl show -p ActiveEnterTimestamp --value "$ARGO_SERVICE" 2>/dev/null || true)"

  for i in $(seq 1 "$max_attempts"); do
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
  local samples="${1:-2}" i result status seconds ms best=""

  if [[ -z "${ARGO_DOMAIN:-}" ]]; then
    return 1
  fi

  for i in $(seq 1 "$samples"); do
    result="$(curl -k -o /dev/null -sS --connect-timeout 3 --max-time 8 \
      -w '%{http_code} %{time_total}' "https://${ARGO_DOMAIN}/" 2>/dev/null || true)"
    read -r status seconds <<< "$result"
    if [[ "$status" =~ ^[0-9]{3}$ && "$status" != "000" && "$seconds" =~ ^[0-9]+([.][0-9]+)?$ ]]; then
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

  status="$(curl -k -sS --connect-timeout 3 --max-time 8 \
    -o /dev/null -w '%{http_code}' "https://${ARGO_DOMAIN}/" 2>/dev/null || true)"

  [[ "$status" != "000" && -n "$status" ]]
}

wait_argo_https_reachable() {
  local attempts="${1:-8}" i

  for i in $(seq 1 "$attempts"); do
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
  systemctl daemon-reload
  enable_argo_refresh_automation
  systemctl restart "$ARGO_SERVICE"
  refresh_argo_domain "$domain_attempts"
}

build_argo_share_files() {
  local allow_existing_fallback="${1:-1}" mode_note tunnel_label uri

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

  uri="$(argo_uri)"
  if argo_is_named_tunnel; then
    tunnel_label="Cloudflare Named Tunnel"
    mode_note="客户端连接地址固定为 ${ARGO_EDGE_SERVER}:443；SNI / Host 使用固定域名 ${ARGO_DOMAIN}。"
  else
    tunnel_label="Cloudflare Quick Tunnel"
    mode_note="客户端连接地址固定为 ${ARGO_EDGE_SERVER}:443；SNI / Host 使用当前 Quick Tunnel 域名。"
  fi

  cat > "$ARGO_SHARE_TXT" <<EOF
domain: $DOMAIN
tunnelMode: ${ARGO_TUNNEL_MODE:-quick}
cloudflareTunnel: ${tunnel_label}
tunnelHost: ${ARGO_DOMAIN}
edgeServer: ${ARGO_EDGE_SERVER}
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

  if command -v qrencode >/dev/null 2>&1; then
    printf '%s' "$uri" | qrencode -o "$ARGO_QR_PNG" -t PNG -s 8 -m 2 >/dev/null 2>&1 || true
  fi
}

install_argo_core() {
  install_sing_box
  install_cloudflared_binary
  normalize_argo_tunnel_state
  if [[ "${ARGO_TUNNEL_MODE:-quick}" == "named" && -z "${ARGO_TUNNEL_TOKEN:-}" ]]; then
    red "固定 Named Tunnel 缺少 Cloudflare Tunnel Token。"
    return 1
  fi
  generate_argo_identity
  ARGO_ENABLED="1"
  write_sing_box_config
  write_argo_service
  systemctl daemon-reload
  systemctl enable "$ARGO_SERVICE" >/dev/null 2>&1 || true
  enable_argo_refresh_automation
  systemctl restart "$ARGO_SERVICE"

  if ! refresh_argo_domain; then
    if argo_is_named_tunnel; then
      yellow "cloudflared 已启动，但固定域名状态未写入；请检查 Tunnel Token。"
    else
      yellow "cloudflared 已启动，但暂未抓到 trycloudflare.com 域名；稍后可在节点信息里刷新查看。"
    fi
  fi

  build_argo_share_files "0" || true
}

install_argo() {
  require_root

  if ! load_state; then
    red "请先完成菜单 1 的主安装，以便写入域名、证书和订阅服务。"
    return
  fi

  prompt_argo_tunnel_config || return
  if argo_is_named_tunnel; then
    yellow "将安装 / 重装 Argo（Cloudflare Named Tunnel + VLESS-WS）"
    yellow "固定域名：${ARGO_FIXED_DOMAIN}；Cloudflare Service: http://localhost:${ARGO_LOCAL_PORT}"
  else
    yellow "将安装 / 重装 Argo（Cloudflare Quick Tunnel + VLESS-WS）"
    yellow "订阅连接地址固定为 ${ARGO_EDGE_SERVER}:443；SNI / Host 使用当前 trycloudflare.com。"
  fi
  backup_existing_files
  arm_auto_rollback
  install_packages
  install_argo_core
  save_state
  install_subscription_service || refresh_subscription_service
  save_state
  build_combined_subscription_files || true
  disarm_auto_rollback

  green "Argo 隧道节点安装完成"
  echo
  show_argo_node_info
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
  if [[ -z "${ARGO_DOMAIN:-}" ]]; then
    return 1
  fi

  if [[ ! -s "$ARGO_SUB_RAW_TXT" ]] || ! grep -Fq "$ARGO_DOMAIN" "$ARGO_SUB_RAW_TXT"; then
    return 0
  fi

  if [[ ! -s "$COMBO_SUB_RAW_TXT" ]] || ! grep -Fq "$ARGO_DOMAIN" "$COMBO_SUB_RAW_TXT"; then
    return 0
  fi

  if has_subscription_service; then
    if [[ ! -s "$SUB_URI_RAW_TXT" ]] || ! grep -Fq "$ARGO_DOMAIN" "$SUB_URI_RAW_TXT"; then
      return 0
    fi
    if [[ ! -s "$SUB_SHADOWROCKET_RAW_TXT" ]] || ! grep -Fq "$ARGO_DOMAIN" "$SUB_SHADOWROCKET_RAW_TXT"; then
      return 0
    fi
    if [[ ! -s "$SUB_CLASH_YAML" ]] || ! grep -Fq "$ARGO_DOMAIN" "$SUB_CLASH_YAML"; then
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
    if [[ ! -f "/etc/systemd/system/${ARGO_SERVICE}" ]]; then
      write_argo_service
      systemctl daemon-reload
    fi
    systemctl enable "$ARGO_SERVICE" >/dev/null 2>&1 || true
    enable_argo_refresh_automation
    if ! systemctl is-active --quiet "$ARGO_SERVICE"; then
      systemctl restart "$ARGO_SERVICE" >/dev/null 2>&1 || true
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
      build_combined_subscription_files || true
      if [[ "$mode" != "subscription-prestart" && "$mode" != "request" ]]; then
        systemctl restart "$SUB_SERVICE" >/dev/null 2>&1 || true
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
    build_subscription_payload_files || true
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
  read -r -p "请选择 [0-7]: " choice

  case "$choice" in
    1) apply_argo_tuning "quic" "auto" ;;
    2) apply_argo_tuning "quic" "4" ;;
    3) apply_argo_tuning "quic" "6" ;;
    4) apply_argo_tuning "http2" "auto" ;;
    5) apply_argo_tuning "http2" "4" ;;
    6) apply_argo_tuning "http2" "6" ;;
    7) refresh_argo_node ;;
    *) ;;
  esac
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
  read -r -p "请选择 [0-3]: " choice

  case "$choice" in
    1) auto_tune_argo ;;
    2) refresh_argo_node ;;
    3) argo_manual_tuning_menu ;;
    *) ;;
  esac
}

build_combined_subscription_files() {
  if ! write_uri_subscription_raw "$COMBO_SUB_RAW_TXT"; then
    rm -f "$COMBO_SUB_RAW_TXT" "$COMBO_SUB_B64_TXT"
    return 1
  fi

  base64 -w 0 < "$COMBO_SUB_RAW_TXT" > "$COMBO_SUB_B64_TXT"
  if has_subscription_service; then
    build_subscription_payload_files || true
  fi
}

install_hysteria2_core() {
  if ! cert_matches_domain || ! cert_is_currently_valid; then
    red "当前域名证书不可用，请先执行菜单 2 修复证书。"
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
  write_hysteria2_config
  apply_hy2_port_hopping_rules
  build_hysteria2_share_files
  return 0
}

install_hysteria2() {
  require_root

  if ! load_state; then
    red "请先完成菜单 1 的主安装，以便复用域名和证书。"
    return
  fi

  yellow "将为当前域名 ${DOMAIN} 安装/重装 Hysteria2（随机高位 UDP 端口）"
  yellow "将按兼容优先方式生成 Hysteria2 自签证书与分享信息"
  backup_existing_files
  arm_auto_rollback
  install_packages
  prompt_hy2_obfs
  install_hysteria2_core
  save_state
  install_subscription_service || refresh_subscription_service
  save_state
  disarm_auto_rollback

  green "Hysteria2 安装完成"
  echo
  show_hysteria2_node_info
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

show_hysteria2_qr_and_subscription() {
  if ! load_state || [[ "${HY2_ENABLED:-0}" != "1" ]]; then
    red "未检测到 Hysteria2 安装记录"
    return
  fi

  if [[ ! -f "$HY2_SHARE_TXT" || ! -f "$HY2_SUB_RAW_TXT" || ! -f "$HY2_SUB_B64_TXT" ]]; then
    build_hysteria2_share_files
  fi

  cyan "=========== Hysteria2 二维码 / 订阅 ==========="
  echo "订阅原文文件: $HY2_SUB_RAW_TXT"
  echo "订阅 Base64 文件: $HY2_SUB_B64_TXT"
  echo "节点二维码 PNG: $HY2_QR_PNG"
  echo
  echo "----- Hysteria2 订阅 Base64 -----"
  cat "$HY2_SUB_B64_TXT"
  echo
  echo

  if command -v qrencode >/dev/null 2>&1; then
    echo "----- Hysteria2 节点二维码 -----"
    qrencode -t ANSIUTF8 < "$HY2_SUB_RAW_TXT" || true
    echo
  else
    yellow "未安装 qrencode，无法在终端显示二维码"
  fi

  cyan "==============================================="
}

show_combined_subscription() {
  if ! load_state; then
    red "未检测到安装记录"
    return
  fi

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
    save_state
  fi

  if ! build_combined_subscription_files; then
    red "未生成可用的合并订阅"
    return
  fi

  cyan "========= 合并 URI 订阅（VLESS / HY2 / AnyTLS / SS2022 / Argo） ========="
  echo "订阅原文文件: $COMBO_SUB_RAW_TXT"
  echo "订阅 Base64 文件: $COMBO_SUB_B64_TXT"
  if has_subscription_service; then
    local sub_url
    sub_url="$(subscription_url)"
    echo "智能订阅链接: $sub_url"
    echo "Clash / mihomo Full: ${sub_url}?target=clash"
    echo "Clash Stable / Argo Only: ${sub_url}?target=clash-stable"
    echo "mihomo Full: ${sub_url}?target=mihomo"
    echo "Clash Full: ${sub_url}?target=clash-full"
    echo "v2rayN/Base64: ${sub_url}?target=v2rayn"
    echo "Base64: ${sub_url}?target=base64"
    echo "Shadowrocket: ${sub_url}?target=shadowrocket"
    echo "Shadowrocket Full: ${sub_url}?target=shadowrocket-full"
    echo "Raw URI: ${sub_url}?target=raw"
  fi
  echo
  echo "----- 合并订阅原文 -----"
  cat "$COMBO_SUB_RAW_TXT"
  echo
  echo "----- 合并订阅 Base64 -----"
  cat "$COMBO_SUB_B64_TXT"
  echo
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

  yellow "此操作将重置 Shadowsocks-2022 密码，并重新生成 Clash / mihomo YAML。"
  backup_existing_files
  arm_auto_rollback
  install_sing_box
  generate_ss2022_password
  write_ss2022_config
  save_state
  build_ss2022_share_files
  refresh_subscription_service
  disarm_auto_rollback

  green "Shadowsocks-2022 密码已重置"
  echo
  show_ss2022_node_info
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

  systemctl disable --now "$HY2_SERVICE" >/dev/null 2>&1 || true
  clear_hy2_port_hopping_rules
  rm -rf /etc/hysteria
  rm -f "$HY2_CLIENT_YAML" "$HY2_CLIENT_OFFICIAL_YAML" "$HY2_CLIENT_SINGBOX_JSON" "$HY2_SHARE_TXT" "$HY2_SUB_RAW_TXT" "$HY2_SUB_NOHOP_RAW_TXT" "$HY2_SUB_B64_TXT" "$HY2_QR_PNG"
  HY2_ENABLED="0"
  HY2_PORT=""
  HY2_PORT_RANGE=""
  HY2_PASSWORD=""
  write_sing_box_config || true
  save_state
  refresh_subscription_service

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

  systemctl disable --now "$MIHOMO_ANYTLS_SERVICE" >/dev/null 2>&1 || true
  rm -rf "$MIHOMO_ANYTLS_DIR"
  rm -f "/etc/systemd/system/${MIHOMO_ANYTLS_SERVICE}" "$ANYTLS_CLIENT_YAML" "$ANYTLS_SHARE_TXT" "$ANYTLS_SUB_RAW_TXT" "$ANYTLS_SUB_B64_TXT" "$ANYTLS_QR_PNG"
  systemctl daemon-reload >/dev/null 2>&1 || true

  ANYTLS_ENABLED="0"
  ANYTLS_PORT=""
  ANYTLS_PASSWORD=""
  ANYTLS_SERVER_ADDR=""
  ANYTLS_TLS_SNI=""
  write_sing_box_config || true
  save_state
  refresh_subscription_service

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

  systemctl disable --now "$MIHOMO_SS2022_SERVICE" >/dev/null 2>&1 || true
  rm -rf "$MIHOMO_SS2022_DIR"
  rm -f "/etc/systemd/system/${MIHOMO_SS2022_SERVICE}" "$SS2022_CLIENT_YAML" "$SS2022_SHARE_TXT" "$SS2022_SUB_RAW_TXT" "$SS2022_SUB_B64_TXT" "$SS2022_QR_PNG"
  systemctl daemon-reload >/dev/null 2>&1 || true

  SS2022_ENABLED="0"
  SS2022_PORT=""
  SS2022_PASSWORD=""
  SS2022_SERVER_ADDR=""
  write_sing_box_config || true
  save_state
  refresh_subscription_service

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

  systemctl disable --now "$ARGO_REFRESH_PATH" "$ARGO_REFRESH_TIMER" "$ARGO_REFRESH_SERVICE" "$ARGO_SERVICE" >/dev/null 2>&1 || true
  rm -f "/etc/systemd/system/${ARGO_SERVICE}" "/etc/systemd/system/${ARGO_REFRESH_SERVICE}" "/etc/systemd/system/${ARGO_REFRESH_TIMER}" "/etc/systemd/system/${ARGO_REFRESH_PATH}" \
    "$ARGO_SHARE_TXT" "$ARGO_SUB_RAW_TXT" "$ARGO_SUB_B64_TXT" "$ARGO_QR_PNG" "$ARGO_BOOT_LOG"
  systemctl daemon-reload >/dev/null 2>&1 || true

  ARGO_ENABLED="0"
  ARGO_LOCAL_PORT=""
  ARGO_UUID=""
  ARGO_WS_PATH=""
  ARGO_DOMAIN=""
  ARGO_PROTOCOL="http2"
  ARGO_EDGE_IP_VERSION="auto"
  write_sing_box_config || true
  save_state
  refresh_subscription_service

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
  if has_vless_install || has_hy2_install || has_anytls_install || has_ss2022_install; then
    echo "5) 重置全部已安装协议"
  fi
  echo "0) 返回"
  read -r -p "请选择: " choice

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
      if has_vless_install; then
        reset_node_identity
      fi
      if has_hy2_install; then
        reset_hysteria2_password
      fi
      if has_anytls_install; then
        reset_anytls_password
      fi
      if has_ss2022_install; then
        reset_ss2022_password
      fi
      ;;
    *)
      ;;
  esac
}

uninstall_menu() {
  local choice

  if ! load_state; then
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
  echo "0) 返回"
  read -r -p "请选择: " choice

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
    *)
      ;;
  esac
}

show_status() {
  local argo_refresh_path_status argo_refresh_status bbr_cc bbr_qdisc bin kernel sing_box_status nginx_status sub_status argo_status tcp_ports udp_ports

  load_state || true

  kernel="$(uname -r 2>/dev/null || true)"
  sing_box_status="$(systemctl is-active "$SING_BOX_SERVICE" 2>/dev/null || true)"
  nginx_status="$(systemctl is-active nginx 2>/dev/null || true)"
  sub_status="$(systemctl is-active "$SUB_SERVICE" 2>/dev/null || true)"
  argo_status="$(systemctl is-active "$ARGO_SERVICE" 2>/dev/null || true)"
  argo_refresh_status="$(systemctl is-active "$ARGO_REFRESH_TIMER" 2>/dev/null || true)"
  argo_refresh_path_status="$(systemctl is-active "$ARGO_REFRESH_PATH" 2>/dev/null || true)"
  bbr_cc="$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || true)"
  bbr_qdisc="$(sysctl -n net.core.default_qdisc 2>/dev/null || true)"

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
  echo "kernel       : ${kernel:-unknown}"
  echo "sing-box     : ${sing_box_status:-unknown}"
  echo "nginx        : ${nginx_status:-unknown}"
  echo "vless        : $(has_vless_install && printf 'enabled' || printf 'disabled')"
  echo "hysteria2    : $(has_hy2_install && printf 'enabled' || printf 'disabled')"
  echo "anytls       : $(has_anytls_install && printf 'enabled' || printf 'disabled')"
  echo "ss2022       : $(has_ss2022_install && printf 'enabled' || printf 'disabled')"
  echo "subscription : ${sub_status:-unknown}"
  echo "argo         : ${argo_status:-unknown}"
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
  ss -ltnp | grep -E "(:|\\])(${tcp_ports})\\b" || true
  udp_ports=""
  if [[ -n "${HY2_PORT:-}" ]]; then
    udp_ports="${HY2_PORT}"
  fi
  if [[ -n "${SS2022_PORT:-}" ]]; then
    udp_ports="${udp_ports:+${udp_ports}|}${SS2022_PORT}"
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
  if ! load_state; then
    red "未检测到安装记录"
    return
  fi

  enable_bbr
  if has_vless_install; then
    systemctl restart nginx
  fi
  if has_sing_box_protocol_install; then
    write_sing_box_config
  fi
  if has_argo_install; then
    write_argo_service
    systemctl daemon-reload
    systemctl enable "$ARGO_SERVICE" >/dev/null 2>&1 || true
    enable_argo_refresh_automation
    systemctl restart "$ARGO_SERVICE"
    ARGO_DOMAIN=""
    refresh_argo_domain || true
    build_argo_share_files "0" || true
    save_state
  fi
  refresh_subscription_service
  green "服务已重启"
}

show_logs() {
  if ! load_state; then
    red "未检测到安装记录"
    return
  fi

  if has_sing_box_protocol_install; then
    echo "========== sing-box 日志（最近 80 行） =========="
    journalctl -u "$SING_BOX_SERVICE" -n 80 --no-pager 2>/dev/null || true
  fi

  if has_vless_install; then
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
    journalctl -u "$ARGO_SERVICE" -n 50 --no-pager 2>/dev/null || true
    echo
    echo "========== Argo 自动刷新日志（最近 50 行） =========="
    journalctl -u "$ARGO_REFRESH_SERVICE" -n 50 --no-pager 2>/dev/null || true
  fi

  if has_subscription_service; then
    echo
    echo "========== 智能订阅服务日志（最近 50 行） =========="
    journalctl -u "$SUB_SERVICE" -n 50 --no-pager 2>/dev/null || true
  fi
}

prompt_install_profile() {
  local choice token
  INSTALL_WANT_VLESS="0"
  INSTALL_WANT_HY2="0"
  INSTALL_WANT_ANYTLS="0"
  INSTALL_WANT_ARGO="0"
  INSTALL_WANT_SS2022="0"
  INSTALL_WANT_BBRV3="0"

  cat <<'EOF'
请选择本次安装内容：
1) VLESS-TCP-REALITY（sing-box）
2) Hysteria2（sing-box）
3) AnyTLS（sing-box 服务端 / Clash 系客户端）
4) Argo / Cloudflare Tunnel（固定域名优先）
5) Shadowsocks-2022（sing-box 服务端 / TCP+UDP）
6) VLESS + Hysteria2 + AnyTLS + Argo + Shadowsocks-2022（不强制换内核）
7) VLESS + Hysteria2 + AnyTLS + Argo + Shadowsocks-2022 + BBRv3（推荐，回车默认）
0) 返回

可输入单项，也可逗号组合，例如：1,2,5
EOF
  read -r -p "请选择 [默认: 7] 或组合: " choice
  choice="${choice:-7}"
  choice="${choice//，/,}"
  choice="${choice//,/ }"

  [[ "$choice" == "0" ]] && return

  for token in $choice; do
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
    *)
      yellow "忽略无效选项: $token"
      ;;
    esac
  done
}

full_install() {
  require_root
  local need_cert_work=0
  local saved_email=""

  if load_state; then
    saved_email="${EMAIL:-}"
  fi

  clear
  cyan "========== 全新安装 / 重装 =========="
  read -r -p "请输入域名: " DOMAIN
  if [[ -z "$DOMAIN" ]]; then
    red "域名不能为空"
    return
  fi

  prompt_install_profile
  if [[ "$INSTALL_WANT_VLESS" != "1" && "$INSTALL_WANT_HY2" != "1" && "$INSTALL_WANT_ANYTLS" != "1" && "$INSTALL_WANT_ARGO" != "1" && "$INSTALL_WANT_SS2022" != "1" ]]; then
    return
  fi

  if [[ "$INSTALL_WANT_ARGO" == "1" ]]; then
    prompt_argo_tunnel_config || return
    if argo_is_named_tunnel && [[ "$INSTALL_WANT_VLESS" == "1" || "$INSTALL_WANT_HY2" == "1" || "$INSTALL_WANT_ANYTLS" == "1" || "$INSTALL_WANT_SS2022" == "1" ]]; then
      yellow "提示：固定 Argo 使用开头输入的域名 ${ARGO_FIXED_DOMAIN} 作为 Cloudflare Tunnel Host/SNI。"
      yellow "同一个域名不适合再同时作为直连高位端口节点的 DNS-only 域名；全协议场景建议给直连协议另用子域名。"
    fi
  fi

  if ! cert_matches_domain || ! cert_is_currently_valid; then
    need_cert_work=1
  fi

  if [[ "$need_cert_work" == "1" ]]; then
    EMAIL="${saved_email:-$(default_acme_email)}"
    yellow "证书邮箱自动使用：${EMAIL}"
  else
    EMAIL="${saved_email:-$(default_acme_email)}"
  fi

  if [[ "$INSTALL_WANT_VLESS" == "1" ]]; then
    systemctl stop "$SING_BOX_SERVICE" 2>/dev/null || true
    determine_install_mode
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
    if argo_is_named_tunnel; then
      yellow "Argo：Cloudflare Named Tunnel + VLESS-WS，本地后端为 sing-box。"
      yellow "固定域名：${ARGO_FIXED_DOMAIN}；Cloudflare Service: http://localhost:${ARGO_LOCAL_PORT}"
    else
      yellow "Argo：Cloudflare Quick Tunnel + VLESS-WS，本地后端为 sing-box。"
      yellow "订阅连接地址固定为 ${ARGO_EDGE_SERVER}:443；SNI / Host 使用当前 trycloudflare.com。"
    fi
  fi

  if [[ "$INSTALL_WANT_SS2022" == "1" ]]; then
    yellow "Shadowsocks-2022：sing-box 入站，随机高位 TCP/UDP 端口。"
    yellow "将导出 ss:// 链接、Clash / mihomo YAML，并写入智能订阅。"
  fi

  if [[ "${INSTALL_WANT_BBRV3:-0}" == "1" ]]; then
    yellow "将尝试安装 XanMod / BBRv3 内核；失败时继续安装协议。"
    yellow "如安装成功，新内核需要重启 VPS 后才会真正生效。"
  fi

  backup_existing_files
  arm_auto_rollback
  apply_install_profile_selection
  if [[ "${INSTALL_WANT_BBRV3:-0}" == "1" ]]; then
    install_packages "0"
    install_bbrv3_kernel
  else
    install_packages
  fi
  if [[ "$need_cert_work" == "1" ]]; then
    install_acme
    issue_cert
  fi

  if [[ "$INSTALL_WANT_HY2" == "1" ]]; then
    prompt_hy2_obfs
  fi

  if [[ "$INSTALL_WANT_VLESS" == "1" ]]; then
    systemctl stop "$SING_BOX_SERVICE" 2>/dev/null || true
    stop_common_services
    check_ports_before_install
    install_sing_box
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
  install_subscription_service || refresh_subscription_service
  save_state
  build_combined_subscription_files || true
  disarm_auto_rollback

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

  if ! load_state; then
    red "未检测到安装记录"
    return
  fi

  if [[ ! -x "$ACME_SH" ]]; then
    red "未找到 acme.sh"
    return
  fi

  stop_common_services

  if port_in_use 80; then
    red "80 端口仍被占用，无法续签"
    show_port_usage 80
    return
  fi

  prepare_acme_http01 || return 1

  if ! "$ACME_SH" --renew -d "$DOMAIN" --ecc --force "${ACME_STANDALONE_LISTEN_ARGS[@]}"; then
    yellow "证书续签失败，尝试继续使用现有证书或备份证书。"
    print_acme_http01_failure_hint
    if ! cert_matches_domain || ! cert_is_currently_valid; then
      restore_cert_from_known_locations || return 1
    fi
  elif ! "$ACME_SH" --install-cert -d "$DOMAIN" --ecc \
    --fullchain-file "${SSL_DIR}/fullchain.cer" \
    --key-file "${SSL_DIR}/private.key" \
    --reloadcmd "systemctl reload nginx || true"; then
    yellow "证书安装失败，尝试恢复旧证书。"
    restore_cert_from_known_locations || return 1
  fi

  if has_vless_install; then
    systemctl restart nginx
  fi
  if has_sing_box_protocol_install; then
    write_sing_box_config
  fi
  if has_subscription_service; then
    systemctl restart "$SUB_SERVICE"
  fi
  green "证书已续签 / 重装完成"
}

uninstall_all() {
  local restore_answer="Y"

  require_root

  yellow "将删除本脚本生成的 sing-box/nginx/hysteria2/anytls/ss2022/argo/订阅 配置与分享文件"
  yellow "不会自动卸载 sing-box/nginx/cloudflared 二进制或软件包"
  read -r -p "确认卸载？[y/N]: " ans
  [[ "$ans" =~ ^[Yy]$ ]] || return

  load_state || true

  if [[ "${INSTALL_MODE:-}" == "migrate" && -n "${LAST_BACKUP_DIR:-}" && -d "${LAST_BACKUP_DIR:-}" ]]; then
    read -r -p "检测到迁移前备份，是否同时恢复旧站点配置？[Y/n]: " restore_answer
    if [[ ! "$restore_answer" =~ ^[Nn]$ ]]; then
      restore_backup_dir "$LAST_BACKUP_DIR"
      rm -rf "$STATE_DIR"
      green "卸载并恢复完成"
      return
    fi
  fi

  if [[ -x "$ACME_SH" && -n "${DOMAIN:-}" ]]; then
    "$ACME_SH" --remove -d "$DOMAIN" --ecc >/dev/null 2>&1 || true
  fi

  stop_all_related
  systemctl disable --now "$HY2_SERVICE" >/dev/null 2>&1 || true
  systemctl disable --now "$MIHOMO_ANYTLS_SERVICE" >/dev/null 2>&1 || true
  systemctl disable --now "$MIHOMO_SS2022_SERVICE" >/dev/null 2>&1 || true
  systemctl disable --now "$SUB_SERVICE" >/dev/null 2>&1 || true
  systemctl disable --now "$ARGO_REFRESH_PATH" "$ARGO_REFRESH_TIMER" "$ARGO_REFRESH_SERVICE" >/dev/null 2>&1 || true
  systemctl disable --now "$ARGO_SERVICE" >/dev/null 2>&1 || true
  clear_hy2_port_hopping_rules

  rm -f "$SING_BOX_CFG" "$XRAY_CFG" "$NGINX_CFG" "$NGINX_REALIP_CFG" "$CLIENT_JSON" "$SHARE_TXT" "$SUB_RAW_TXT" "$SUB_B64_TXT" "$NODE_QR_PNG" \
    "$HY2_CLIENT_YAML" "$HY2_CLIENT_OFFICIAL_YAML" "$HY2_CLIENT_SINGBOX_JSON" "$HY2_SHARE_TXT" "$HY2_SUB_RAW_TXT" "$HY2_SUB_NOHOP_RAW_TXT" "$HY2_SUB_B64_TXT" "$HY2_QR_PNG" \
    "$ANYTLS_CLIENT_YAML" "$ANYTLS_SHARE_TXT" "$ANYTLS_SUB_RAW_TXT" "$ANYTLS_SUB_B64_TXT" "$ANYTLS_QR_PNG" \
    "$SS2022_CLIENT_YAML" "$SS2022_SHARE_TXT" "$SS2022_SUB_RAW_TXT" "$SS2022_SUB_B64_TXT" "$SS2022_QR_PNG" \
    "$ARGO_SHARE_TXT" "$ARGO_SUB_RAW_TXT" "$ARGO_SUB_B64_TXT" "$ARGO_QR_PNG" "$ARGO_BOOT_LOG" \
    "$SUB_SERVER_SCRIPT" "$INSTALL_SCRIPT" "$COMBO_SUB_RAW_TXT" "$COMBO_SUB_B64_TXT" "$BBR_SYSCTL" "$DUAL_STACK_SYSCTL" "$XANMOD_APT_LIST" "$XANMOD_KEYRING" \
    "$SING_BOX_SERVICE_TUNING" "$XRAY_SERVICE_TUNING" "$MIHOMO_ANYTLS_SERVICE_TUNING" "$MIHOMO_SS2022_SERVICE_TUNING"
  rmdir "$SING_BOX_SERVICE_TUNING_DIR" "$XRAY_SERVICE_TUNING_DIR" "$MIHOMO_ANYTLS_SERVICE_TUNING_DIR" "$MIHOMO_SS2022_SERVICE_TUNING_DIR" >/dev/null 2>&1 || true
  rm -f "/etc/systemd/system/${SING_BOX_SERVICE}" "/etc/systemd/system/${MIHOMO_ANYTLS_SERVICE}" "/etc/systemd/system/${MIHOMO_SS2022_SERVICE}" "/etc/systemd/system/${SUB_SERVICE}" \
    "/etc/systemd/system/${ARGO_SERVICE}" "/etc/systemd/system/${ARGO_REFRESH_SERVICE}" "/etc/systemd/system/${ARGO_REFRESH_TIMER}" "/etc/systemd/system/${ARGO_REFRESH_PATH}"
  rm -rf /etc/hysteria
  rm -rf "$SING_BOX_DIR" "$MIHOMO_ANYTLS_DIR" "$MIHOMO_SS2022_DIR" "$SUBSCRIPTION_DIR" "$WEB_ROOT" "$SSL_DIR" "$STATE_DIR"
  systemctl daemon-reload >/dev/null 2>&1 || true

  green "卸载完成（仅清理本脚本生成内容）"
}

show_help() {
  cat <<EOF
Usage:
  ./scripts/install.sh
  ./scripts/install.sh --help
  ./scripts/install.sh --version

This script opens an interactive menu for:
  1) Install / reinstall (choose VLESS / HY2 / AnyTLS / SS2022 / Argo / combinations)
  2) Renew certificate
  3) Show node info + URL + QR
  4) Show service status
  5) Restart services
  6) Show logs
  7) Reset parameters
  8) Restore latest backup
  9) Uninstall
EOF
}

menu() {
  while true; do
    clear
    cat <<EOF
=============================================
      VLESS + HY2 + AnyTLS + SS2022 + Argo 一键脚本
=============================================
1) 全新安装 / 重装
2) 重签 / 续签证书
3) 查看节点信息 / URL / 二维码
4) 查看服务状态
5) 重启服务
6) 查看日志
7) 重置参数
8) 恢复最近备份
9) 卸载
0) 退出
=============================================
EOF
    read -r -p "请选择 [0-9]: " choice
    case "$choice" in
      1) full_install; pause ;;
      2) renew_cert; pause ;;
      3) show_node_info; pause ;;
      4) show_status; pause ;;
      5) restart_services; pause ;;
      6) show_logs; pause ;;
      7) reset_menu; pause ;;
      8) restore_latest_backup; pause ;;
      9) uninstall_menu; pause ;;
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
    --refresh-argo-subscription)
      refresh_argo_subscription_once "${2:-manual}"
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
