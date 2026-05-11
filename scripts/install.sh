#!/usr/bin/env bash
set -Eeuo pipefail

APP_NAME="vless-xhttp-reality-self"
APP_VERSION="0.13.1"

STATE_DIR="/etc/${APP_NAME}"
STATE_FILE="${STATE_DIR}/install.env"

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

BACKUP_ROOT="/root/${APP_NAME}-backup"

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
  curl -fsSL -H "jshook: $(get_effective_jshook)" "$url" "$@"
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

load_state() {
  [[ -f "$STATE_FILE" ]] || return 1
  # shellcheck disable=SC1090
  source "$STATE_FILE"
}

has_vless_install() {
  [[ -n "${UUID:-}" && -n "${PUBLIC_KEY:-}" && -f "$XRAY_CFG" ]]
}

has_hy2_install() {
  [[ "${HY2_ENABLED:-0}" == "1" && -n "${HY2_PASSWORD:-}" && -f "$HYSTERIA_CFG" ]]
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
  systemctl stop xray 2>/dev/null || true
  systemctl stop "$HY2_SERVICE" 2>/dev/null || true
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

  for hy2_file in "$HY2_CLIENT_YAML" "$HY2_CLIENT_OFFICIAL_YAML" "$HY2_CLIENT_SINGBOX_JSON" "$HY2_SHARE_TXT" "$HY2_SUB_RAW_TXT" "$HY2_SUB_B64_TXT" "$HY2_QR_PNG" "$COMBO_SUB_RAW_TXT" "$COMBO_SUB_B64_TXT"; do
    if [[ -f "$hy2_file" ]]; then
      mkdir -p "$LAST_BACKUP_DIR$(dirname "$hy2_file")"
      cp -a "$hy2_file" "$LAST_BACKUP_DIR$hy2_file"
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
  local backup_dir="$1"

  if [[ -z "$backup_dir" || ! -d "$backup_dir" ]]; then
    red "备份目录不存在: ${backup_dir:-<empty>}"
    return 1
  fi

  stop_all_related

  rm -f "$NGINX_CFG" "$NGINX_REALIP_CFG" "$CLIENT_JSON" "$SHARE_TXT" "$SUB_RAW_TXT" "$SUB_B64_TXT" "$NODE_QR_PNG" \
    "$HY2_CLIENT_YAML" "$HY2_CLIENT_OFFICIAL_YAML" "$HY2_CLIENT_SINGBOX_JSON" "$HY2_SHARE_TXT" "$HY2_SUB_RAW_TXT" "$HY2_SUB_B64_TXT" "$HY2_QR_PNG" \
    "$COMBO_SUB_RAW_TXT" "$COMBO_SUB_B64_TXT"
  rm -rf "$WEB_ROOT" "$SSL_DIR"

  if [[ -d "$backup_dir/etc/nginx" ]]; then
    rm -rf /etc/nginx
    mkdir -p /etc
    cp -a "$backup_dir/etc/nginx" /etc/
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

  if [[ -d "$backup_dir/etc/hysteria" ]]; then
    rm -rf /etc/hysteria
    mkdir -p /etc
    cp -a "$backup_dir/etc/hysteria" /etc/
  else
    rm -rf /etc/hysteria
  fi

  for hy2_file in "$HY2_CLIENT_YAML" "$HY2_CLIENT_OFFICIAL_YAML" "$HY2_CLIENT_SINGBOX_JSON" "$HY2_SHARE_TXT" "$HY2_SUB_RAW_TXT" "$HY2_SUB_B64_TXT" "$HY2_QR_PNG" "$COMBO_SUB_RAW_TXT" "$COMBO_SUB_B64_TXT"; do
    if [[ -f "$backup_dir$hy2_file" ]]; then
      mkdir -p "$(dirname "$hy2_file")"
      cp -a "$backup_dir$hy2_file" "$hy2_file"
    else
      rm -f "$hy2_file"
    fi
  done

  if [[ -d /etc/nginx && -x "$(command -v nginx 2>/dev/null)" ]]; then
    nginx -t
    systemctl enable nginx >/dev/null 2>&1 || true
    systemctl restart nginx
  fi

  if [[ -f "$XRAY_CFG" && -x "$(command -v xray 2>/dev/null)" ]]; then
    xray run -test -c "$XRAY_CFG"
    systemctl enable xray >/dev/null 2>&1 || true
    systemctl restart xray
  fi

  if [[ -f "$HYSTERIA_CFG" && -x "$(command -v hysteria 2>/dev/null)" ]]; then
    systemctl enable "$HY2_SERVICE" >/dev/null 2>&1 || true
    systemctl restart "$HY2_SERVICE"
  else
    systemctl disable --now "$HY2_SERVICE" >/dev/null 2>&1 || true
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
  apt-get install -y curl socat openssl nginx jq ca-certificates python3 qrencode iptables nftables cron || \
    apt-get install -y curl socat openssl nginx jq ca-certificates python3 qrencode iptables nftables
  if command -v systemctl >/dev/null 2>&1; then
    systemctl enable --now cron >/dev/null 2>&1 || systemctl enable --now crond >/dev/null 2>&1 || true
  fi
}

install_xray() {
  if ! command -v xray >/dev/null 2>&1; then
    bash <(curl_fsSL https://raw.githubusercontent.com/XTLS/Xray-install/main/install-release.sh) install
  fi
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

issue_cert() {
  mkdir -p "$SSL_DIR"

  if cert_matches_domain && cert_is_currently_valid; then
    green "检测到当前域名已有可用证书，跳过重新申请。"
    yellow "如需强制更新证书，请使用菜单 2。"
    chmod 600 "$SSL_DIR/private.key" || true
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

  "$ACME_SH" --set-default-ca --server letsencrypt
  "$ACME_SH" --issue -d "$DOMAIN" --standalone --keylength ec-256 --force
  "$ACME_SH" --install-cert -d "$DOMAIN" --ecc \
    --fullchain-file "$SSL_DIR/fullchain.cer" \
    --key-file "$SSL_DIR/private.key" \
    --reloadcmd "systemctl reload nginx || true"

  chmod 600 "$SSL_DIR/private.key" || true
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
    listen 127.0.0.1:${TARGET_PORT} ssl http2 proxy_protocol;
    server_name ${DOMAIN};

    set_real_ip_from 127.0.0.1;
    real_ip_header proxy_protocol;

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
  mkdir -p /etc/nginx/conf.d
  cat > "$NGINX_REALIP_CFG" <<EOF
set_real_ip_from 127.0.0.1;
real_ip_header proxy_protocol;
EOF
}

migrate_existing_nginx_to_target_port() {
  local changed=0 file

  write_nginx_realip_conf

  if nginx_active_config_has_target_port && ! nginx_active_config_has_443; then
    yellow "检测到 Nginx 已监听在 127.0.0.1:${TARGET_PORT}，跳过重复迁移"
    cleanup_generated_nginx_files
    write_nginx_realip_conf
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
        if part == 'default_server':
            continue
        new_parts.append(part)

    if not replaced:
        out.append(line)
        continue

    if 'proxy_protocol' not in new_parts:
        new_parts.append('proxy_protocol')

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

  nginx -t
  systemctl enable nginx >/dev/null 2>&1 || true
  systemctl restart nginx
}

generate_keys_and_ids() {
  UUID="$(cat /proc/sys/kernel/random/uuid)"
  XHTTP_PATH="/$(openssl rand -hex 8)"
  SHORT_ID="$(openssl rand -hex 8)"

  local keys
  keys="$(xray x25519)"
  PRIVATE_KEY="$(sed -nE 's/^(PrivateKey|Private key):[[:space:]]*//p' <<<"$keys" | head -n 1)"
  PUBLIC_KEY="$(sed -nE 's/^(Password \(PublicKey\)|PublicKey|Public key):[[:space:]]*//p' <<<"$keys" | head -n 1)"

  if [[ -z "$PRIVATE_KEY" || -z "$PUBLIC_KEY" ]]; then
    red "xray x25519 生成失败"
    echo "$keys"
    exit 1
  fi
}

write_xray_config() {
  mkdir -p /usr/local/etc/xray

  cat > "$XRAY_CFG" <<EOF
{
  "log": {
    "loglevel": "warning"
  },
  "inbounds": [
    {
      "listen": "@xhttp",
      "protocol": "vless",
      "settings": {
        "decryption": "none",
        "clients": [
          {
            "id": "$UUID",
            "email": "node@$DOMAIN"
          }
        ]
      },
      "streamSettings": {
        "network": "xhttp",
        "xhttpSettings": {
          "path": "$XHTTP_PATH"
        }
      },
      "sniffing": {
        "enabled": true,
        "destOverride": [
          "http",
          "tls",
          "quic"
        ]
      }
    },
    {
      "listen": "0.0.0.0",
      "port": 443,
      "protocol": "vless",
      "settings": {
        "decryption": "none",
        "fallbacks": [
          {
            "dest": "@xhttp"
          }
        ]
      },
      "streamSettings": {
        "network": "raw",
        "security": "reality",
        "realitySettings": {
          "show": false,
          "target": "127.0.0.1:$TARGET_PORT",
          "xver": 1,
          "serverNames": [
            "$DOMAIN"
          ],
          "privateKey": "$PRIVATE_KEY",
          "shortIds": [
            "$SHORT_ID"
          ]
        }
      }
    }
  ],
  "outbounds": [
    {
      "protocol": "freedom",
      "tag": "direct"
    },
    {
      "protocol": "blackhole",
      "tag": "block"
    }
  ]
}
EOF

  xray run -test -c "$XRAY_CFG"
  systemctl enable xray >/dev/null 2>&1 || true
  systemctl restart xray
}

urlenc() {
  jq -rn --arg v "$1" '$v|@uri'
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
  HY2_SERVER_ADDR="$DOMAIN"
  HY2_TLS_SNI="$DOMAIN"
}

build_client_files() {
  local e_path e_sni e_pbk e_sid e_label uri
  e_path="$(urlenc "$XHTTP_PATH")"
  e_sni="$(urlenc "$DOMAIN")"
  e_pbk="$(urlenc "$PUBLIC_KEY")"
  e_sid="$(urlenc "$SHORT_ID")"
  e_label="$(urlenc "${DOMAIN}-xhttp-self")"

  cat > "$CLIENT_JSON" <<EOF
{
  "outbounds": [
    {
      "protocol": "vless",
      "settings": {
        "vnext": [
          {
            "address": "$DOMAIN",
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
        "network": "xhttp",
        "security": "reality",
        "xhttpSettings": {
          "path": "$XHTTP_PATH"
        },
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

  uri="vless://${UUID}@${DOMAIN}:443?encryption=none&security=reality&sni=${e_sni}&fp=chrome&pbk=${e_pbk}&sid=${e_sid}&type=xhttp&path=${e_path}#${e_label}"

  cat > "$SHARE_TXT" <<EOF
domain: $DOMAIN
uuid: $UUID
publicKey: $PUBLIC_KEY
shortId: $SHORT_ID
path: $XHTTP_PATH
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

  if has_vless_install && [[ ! -f "$CLIENT_JSON" || ! -f "$SHARE_TXT" ]]; then
    build_client_files
  fi

  if has_hy2_install && [[ ! -f "$HY2_SHARE_TXT" || ! -f "$HY2_CLIENT_YAML" ]]; then
    build_hysteria2_share_files
  fi

  build_combined_subscription_files || true

  cyan "================ 节点信息 ================"

  if has_vless_install; then
    echo "[VLESS URL]"
    sed -n '/^=== VLESS URI ===$/ {n;p;}' "$SHARE_TXT"
    echo
    if command -v qrencode >/dev/null 2>&1 && [[ -f "$SUB_RAW_TXT" ]]; then
      echo "----- VLESS 二维码 -----"
      qrencode -t ANSIUTF8 < "$SUB_RAW_TXT" || true
      echo
    fi
  fi

  if has_hy2_install; then
    echo "[Hysteria2 URL]"
    sed -n '/^=== Hysteria2 URI ===$/ {n;p;}' "$HY2_SHARE_TXT"
    echo
    if command -v qrencode >/dev/null 2>&1 && [[ -f "$HY2_SUB_RAW_TXT" ]]; then
      echo "----- Hysteria2 二维码 -----"
      qrencode -t ANSIUTF8 < "$HY2_SUB_RAW_TXT" || true
      echo
    fi
  fi

  if ! has_vless_install && ! has_hy2_install; then
    yellow "未检测到可展示的协议配置"
  fi

  cyan "========================================"
}

install_hysteria2_binary() {
  if command -v hysteria >/dev/null 2>&1 && systemctl list-unit-files 2>/dev/null | grep -q "^${HY2_SERVICE}"; then
    return 0
  fi

  HYSTERIA_USER=root bash <(curl_fsSL https://get.hy2.sh/)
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

write_hysteria2_config() {
  mkdir -p /etc/hysteria

  cat > "$HYSTERIA_CFG" <<EOF
listen: :${HY2_PORT}

tls:
  cert: ${SSL_DIR}/fullchain.cer
  key: ${SSL_DIR}/private.key
  sniGuard: strict

auth:
  type: password
  password: ${HY2_PASSWORD}

quic:
  initStreamReceiveWindow: 16777216
  maxStreamReceiveWindow: 16777216
  initConnReceiveWindow: 33554432
  maxConnReceiveWindow: 33554432

masquerade:
  type: proxy
  proxy:
    url: ${HY2_MASQUERADE_URL}
    rewriteHost: true
EOF

  if [[ "${HY2_OBFS_ENABLED:-0}" == "1" ]]; then
    cat >> "$HYSTERIA_CFG" <<EOF

obfs:
  type: salamander
  salamander:
    password: ${HY2_OBFS_PASSWORD}
EOF
  fi

  systemctl enable --now "$HY2_SERVICE"
  systemctl restart "$HY2_SERVICE"
}

build_hysteria2_share_files() {
  local e_auth e_label e_obfs_pass nohop_uri uri pin_sha256 pubkey_pin_sha256
  pin_sha256="$(calc_cert_pin_sha256)"
  pubkey_pin_sha256="$(calc_cert_public_key_pin_sha256)"
  e_auth="$(urlenc "$HY2_PASSWORD")"
  e_label="$(urlenc "${DOMAIN}-hy2")"
  uri="hysteria2://${e_auth}@${HY2_SERVER_ADDR}:${HY2_PORT},${HY2_PORT_RANGE}/?insecure=1&sni=${HY2_TLS_SNI}"
  nohop_uri="hysteria2://${e_auth}@${HY2_SERVER_ADDR}:${HY2_PORT}/?insecure=1&sni=${HY2_TLS_SNI}"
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
      "up_mbps": 100,
      "down_mbps": 1000,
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

build_combined_subscription_files() {
  : > "$COMBO_SUB_RAW_TXT"

  if [[ -f "$SUB_RAW_TXT" ]]; then
    sed '/^[[:space:]]*$/d' "$SUB_RAW_TXT" >> "$COMBO_SUB_RAW_TXT"
  fi

  if [[ "${HY2_ENABLED:-0}" == "1" && -f "$HY2_SUB_RAW_TXT" ]]; then
    sed '/^[[:space:]]*$/d' "$HY2_SUB_RAW_TXT" >> "$COMBO_SUB_RAW_TXT"
  fi

  if [[ ! -s "$COMBO_SUB_RAW_TXT" ]]; then
    rm -f "$COMBO_SUB_RAW_TXT" "$COMBO_SUB_B64_TXT"
    return 1
  fi

  base64 -w 0 < "$COMBO_SUB_RAW_TXT" > "$COMBO_SUB_B64_TXT"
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
  write_hysteria2_config
  apply_hy2_port_hopping_rules
  HY2_ENABLED="1"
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
  build_combined_subscription_files || true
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
  cat "$HY2_SHARE_TXT"
  echo
  cyan "二维码/订阅：请在菜单选择 4 查看（含 VLESS / HY2 / 合并订阅）"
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

  if [[ ! -f "$CLIENT_JSON" || ! -f "$SHARE_TXT" || ! -f "$SUB_RAW_TXT" || ! -f "$SUB_B64_TXT" ]]; then
    build_client_files
  fi

  if [[ "${HY2_ENABLED:-0}" == "1" && ( ! -f "$HY2_SHARE_TXT" || ! -f "$HY2_SUB_RAW_TXT" || ! -f "$HY2_SUB_B64_TXT" ) ]]; then
    build_hysteria2_share_files
  fi

  if ! build_combined_subscription_files; then
    red "未生成可用的合并订阅"
    return
  fi

  cyan "============ 合并订阅（VLESS + HY2） ============"
  echo "订阅原文文件: $COMBO_SUB_RAW_TXT"
  echo "订阅 Base64 文件: $COMBO_SUB_B64_TXT"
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
  build_combined_subscription_files || true
  disarm_auto_rollback

  green "Hysteria2 密码已重置"
  echo
  show_hysteria2_node_info
}

uninstall_hysteria2() {
  require_root

  if ! load_state || [[ "${HY2_ENABLED:-0}" != "1" ]]; then
    red "未检测到 Hysteria2 安装记录"
    return
  fi

  yellow "将停止并清理 Hysteria2 配置与分享文件"
  yellow "不会自动卸载 Hysteria 二进制"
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
  save_state
  build_combined_subscription_files || true

  green "Hysteria2 已卸载（配置级）"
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
  if has_vless_install && has_hy2_install; then
    echo "3) 全部重置"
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
      if has_vless_install; then
        reset_node_identity
      fi
      if has_hy2_install; then
        reset_hysteria2_password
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
  echo "0) 返回"
  read -r -p "请选择: " choice

  case "$choice" in
    1) uninstall_all ;;
    2)
      if has_hy2_install; then
        uninstall_hysteria2
      fi
      ;;
    *)
      ;;
  esac
}

show_status() {
  local xray_status nginx_status hy2_status

  load_state || true

  xray_status="$(systemctl is-active xray 2>/dev/null || true)"
  nginx_status="$(systemctl is-active nginx 2>/dev/null || true)"
  hy2_status="$(systemctl is-active "$HY2_SERVICE" 2>/dev/null || true)"

  echo "version      : ${APP_VERSION}"
  echo "install_mode : ${INSTALL_MODE:-unknown}"
  echo "target_port  : ${TARGET_PORT:-unknown}"
  echo "hy2_port     : ${HY2_PORT:-unknown}"
  echo "xray         : ${xray_status:-unknown}"
  echo "nginx        : ${nginx_status:-unknown}"
  echo "hysteria2    : ${hy2_status:-unknown}"
  echo

  if command -v xray >/dev/null 2>&1; then
    echo "xray version:"
    xray version | head -n 1 || true
    echo
  fi

  echo "监听端口："
  ss -ltnp | grep -E "(:|\\])(80|443|${TARGET_PORT:-$DEFAULT_TARGET_PORT})\\b" || true
  ss -lunp | grep -E "(:|\\])(${HY2_PORT:-443})\\b" || true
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

  systemctl restart nginx
  systemctl restart xray
  if [[ "${HY2_ENABLED:-0}" == "1" ]]; then
    systemctl restart "$HY2_SERVICE"
  fi
  green "服务已重启"
}

show_logs() {
  if ! load_state; then
    red "未检测到安装记录"
    return
  fi

  echo "========== xray 日志（最近 50 行） =========="
  journalctl -u xray -n 50 --no-pager 2>/dev/null || true
  echo
  echo "========== nginx 错误日志（最近 50 行） =========="
  if [[ -f /var/log/nginx/error.log ]]; then
    tail -n 50 /var/log/nginx/error.log || true
  else
    echo "未找到 /var/log/nginx/error.log"
  fi

  if [[ "${HY2_ENABLED:-0}" == "1" ]]; then
    echo
    echo "========== Hysteria2 日志（最近 50 行） =========="
    journalctl -u "$HY2_SERVICE" -n 50 --no-pager 2>/dev/null || true
  fi
}

prompt_install_profile() {
  local choice
  INSTALL_WANT_VLESS="0"
  INSTALL_WANT_HY2="0"

  cat <<'EOF'
请选择本次安装内容：
1) 仅安装 / 重装 VLESS-XHTTP-REALITY
2) 仅安装 / 重装 Hysteria2
3) 同时安装 / 重装 VLESS + Hysteria2
0) 返回
EOF
  read -r -p "请选择 [0-3]: " choice

  case "$choice" in
    1)
      INSTALL_WANT_VLESS="1"
      ;;
    2)
      INSTALL_WANT_HY2="1"
      ;;
    3)
      INSTALL_WANT_VLESS="1"
      INSTALL_WANT_HY2="1"
      ;;
    *)
      ;;
  esac
}

full_install() {
  require_root
  local need_cert_work=0
  local saved_email=""
  local input_email=""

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
  if [[ "$INSTALL_WANT_VLESS" != "1" && "$INSTALL_WANT_HY2" != "1" ]]; then
    return
  fi

  if ! cert_matches_domain || ! cert_is_currently_valid; then
    need_cert_work=1
  fi

  if [[ "$need_cert_work" == "1" ]]; then
    read -r -p "请输入邮箱${saved_email:+ [默认: $saved_email]}: " input_email
    EMAIL="${input_email:-$saved_email}"
    if [[ -z "$EMAIL" ]]; then
      red "当前需要申请/修复证书，邮箱不能为空"
      return
    fi
  else
    EMAIL="${saved_email:-}"
  fi

  if [[ "$INSTALL_WANT_VLESS" == "1" ]]; then
    systemctl stop xray 2>/dev/null || true
    determine_install_mode
    yellow "警告：此操作会覆盖 ${XRAY_CFG}"
    yellow "Nginx 模式：${INSTALL_MODE}"
    if [[ "$INSTALL_MODE" == "migrate" ]]; then
      yellow "将尝试把现有 Nginx 的 443 站点迁移到 127.0.0.1:${TARGET_PORT}"
    else
      yellow "将写入伪装站配置 ${NGINX_CFG}"
    fi
  fi

  if [[ "$INSTALL_WANT_HY2" == "1" ]]; then
    yellow "将安装 / 重装 Hysteria2（随机高位 UDP 端口）"
    yellow "将按严格证书模式使用域名证书与高位 UDP 端口"
  fi

  backup_existing_files
  arm_auto_rollback
  install_packages
  if [[ "$need_cert_work" == "1" ]]; then
    install_acme
    issue_cert
  fi

  if [[ "$INSTALL_WANT_HY2" == "1" ]]; then
    prompt_hy2_obfs
  fi

  if [[ "$INSTALL_WANT_VLESS" == "1" ]]; then
    systemctl stop xray 2>/dev/null || true
    stop_common_services
    check_ports_before_install
    install_xray
    generate_keys_and_ids
    cleanup_generated_nginx_files

    if [[ "$INSTALL_MODE" == "migrate" ]]; then
      migrate_existing_nginx_to_target_port
    else
      write_fake_site
      write_nginx_fake_conf
    fi

    write_xray_config
  fi

  if [[ "$INSTALL_WANT_HY2" == "1" ]]; then
    install_hysteria2_core
  fi

  save_state
  if has_vless_install; then
    build_client_files
  fi
  if has_hy2_install; then
    build_hysteria2_share_files
  fi
  build_combined_subscription_files || true
  disarm_auto_rollback

  green "安装完成"
  echo
  show_node_info
}

reset_node_identity() {
  require_root

  if ! load_state; then
    red "未检测到安装记录"
    return
  fi

  yellow "此操作将重置以下项目："
  echo "  - UUID"
  echo "  - XHTTP path"
  echo "  - REALITY shortId"
  echo "  - REALITY key pair"
  echo
  yellow "不会重新签发证书，也不会改动现有 Nginx 迁移模式。"
  backup_existing_files
  arm_auto_rollback
  generate_keys_and_ids
  write_xray_config
  save_state
  build_client_files
  build_combined_subscription_files || true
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

  "$ACME_SH" --renew -d "$DOMAIN" --ecc --force
  "$ACME_SH" --install-cert -d "$DOMAIN" --ecc \
    --fullchain-file "${SSL_DIR}/fullchain.cer" \
    --key-file "${SSL_DIR}/private.key" \
    --reloadcmd "systemctl reload nginx || true"

  systemctl restart nginx
  if [[ "${HY2_ENABLED:-0}" == "1" ]]; then
    systemctl restart "$HY2_SERVICE"
  fi
  green "证书已续签 / 重装完成"
}

uninstall_all() {
  local restore_answer="Y"

  require_root

  yellow "将删除本脚本生成的 xray/nginx 配置与分享文件"
  yellow "不会自动卸载 xray/nginx 软件包"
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
  clear_hy2_port_hopping_rules

  rm -f "$XRAY_CFG" "$NGINX_CFG" "$NGINX_REALIP_CFG" "$CLIENT_JSON" "$SHARE_TXT" "$SUB_RAW_TXT" "$SUB_B64_TXT" "$NODE_QR_PNG" \
    "$HY2_CLIENT_YAML" "$HY2_CLIENT_OFFICIAL_YAML" "$HY2_CLIENT_SINGBOX_JSON" "$HY2_SHARE_TXT" "$HY2_SUB_RAW_TXT" "$HY2_SUB_B64_TXT" "$HY2_QR_PNG" \
    "$COMBO_SUB_RAW_TXT" "$COMBO_SUB_B64_TXT"
  rm -rf /etc/hysteria
  rm -rf "$WEB_ROOT" "$SSL_DIR" "$STATE_DIR"

  green "卸载完成（仅清理本脚本生成内容）"
}

show_help() {
  cat <<EOF
Usage:
  ./scripts/install.sh
  ./scripts/install.sh --help
  ./scripts/install.sh --version

This script opens an interactive menu for:
  1) Install / reinstall (choose VLESS / HY2 / BOTH)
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
       VLESS + Hysteria2 一键脚本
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

main "${1:-menu}"
