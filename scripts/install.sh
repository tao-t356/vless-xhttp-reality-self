#!/usr/bin/env bash
set -Eeuo pipefail

APP_NAME="vless-xhttp-reality-self"
VERSION="0.2.0"
STATE_DIR="/etc/${APP_NAME}"
STATE_FILE="${STATE_DIR}/install.env"
XRAY_CFG="/usr/local/etc/xray/config.json"
NGINX_CFG="/etc/nginx/conf.d/${APP_NAME}.conf"
WEB_ROOT="/var/www/${APP_NAME}"
SSL_DIR="/etc/ssl/${APP_NAME}"
CLIENT_JSON="/root/${APP_NAME}-client.json"
SHARE_TXT="/root/${APP_NAME}-share.txt"
TARGET_PORT="8001"
ACME_SH="/root/.acme.sh/acme.sh"
BACKUP_ROOT="/root/${APP_NAME}-backup"

green()  { echo -e "\033[32m$*\033[0m"; }
yellow() { echo -e "\033[33m$*\033[0m"; }
red()    { echo -e "\033[31m$*\033[0m"; }
cyan()   { echo -e "\033[36m$*\033[0m"; }

on_error() {
  local exit_code=$?
  red "脚本执行失败，行号: ${BASH_LINENO[0]:-unknown}，退出码: ${exit_code}"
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
      yellow "当前脚本按 Debian / Ubuntu 适配，继续前请自行确认兼容性。"
      ;;
  esac
}

load_state() {
  [[ -f "$STATE_FILE" ]] || return 1
  # shellcheck disable=SC1090
  source "$STATE_FILE"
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
  } > "$STATE_FILE"
  chmod 600 "$STATE_FILE"
}

stop_common_services() {
  systemctl stop nginx 2>/dev/null || true
  systemctl stop apache2 2>/dev/null || true
  systemctl stop caddy 2>/dev/null || true
}

stop_all_related() {
  systemctl stop xray 2>/dev/null || true
  stop_common_services
}

backup_existing_files() {
  local ts backup_dir copied=0
  ts="$(date +%Y%m%d-%H%M%S)"
  backup_dir="${BACKUP_ROOT}/${ts}"

  mkdir -p "$backup_dir"

  if [[ -f "$XRAY_CFG" ]]; then
    mkdir -p "$backup_dir$(dirname "$XRAY_CFG")"
    cp -a "$XRAY_CFG" "$backup_dir$XRAY_CFG"
    copied=1
  fi

  if [[ -f "$NGINX_CFG" ]]; then
    mkdir -p "$backup_dir$(dirname "$NGINX_CFG")"
    cp -a "$NGINX_CFG" "$backup_dir$NGINX_CFG"
    copied=1
  fi

  if [[ -d "$WEB_ROOT" ]]; then
    mkdir -p "$backup_dir$(dirname "$WEB_ROOT")"
    cp -a "$WEB_ROOT" "$backup_dir$WEB_ROOT"
    copied=1
  fi

  if [[ -d "$SSL_DIR" ]]; then
    mkdir -p "$backup_dir$(dirname "$SSL_DIR")"
    cp -a "$SSL_DIR" "$backup_dir$SSL_DIR"
    copied=1
  fi

  if [[ -f "$STATE_FILE" ]]; then
    mkdir -p "$backup_dir$(dirname "$STATE_FILE")"
    cp -a "$STATE_FILE" "$backup_dir$STATE_FILE"
    copied=1
  fi

  if [[ $copied -eq 1 ]]; then
    green "已备份现有配置到: $backup_dir"
  else
    rm -rf "$backup_dir"
    yellow "未检测到需要备份的旧配置"
  fi
}

port_in_use() {
  local port="$1"
  ss -ltn | awk '{print $4}' | grep -Eq "(:|\\])${port}$"
}

check_ports_before_install() {
  if port_in_use 443; then
    red "443 端口仍被占用，无法继续。"
    ss -ltnp | grep -E '(:|\\])443\\b' || true
    exit 1
  fi

  if port_in_use 80; then
    red "80 端口仍被占用，无法签发证书。"
    ss -ltnp | grep -E '(:|\\])80\\b' || true
    exit 1
  fi

  if port_in_use "$TARGET_PORT"; then
    red "${TARGET_PORT} 端口仍被占用，无法部署本地伪装站。"
    ss -ltnp | grep -E "(:|\\])${TARGET_PORT}\\b" || true
    exit 1
  fi
}

install_packages() {
  export DEBIAN_FRONTEND=noninteractive
  apt-get update
  apt-get install -y curl socat openssl nginx jq ca-certificates
}

install_xray() {
  if ! command -v xray >/dev/null 2>&1; then
    bash <(curl -fsSL https://raw.githubusercontent.com/XTLS/Xray-install/main/install-release.sh) install
  fi
}

install_acme() {
  if [[ ! -x "$ACME_SH" ]]; then
    curl -fsSL https://get.acme.sh | sh -s email="$EMAIL"
  fi
}

issue_cert() {
  mkdir -p "$SSL_DIR"

  stop_common_services
  if port_in_use 80; then
    red "申请证书前检测到 80 端口被占用"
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

write_nginx_conf() {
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

generate_keys_and_ids() {
  UUID="$(cat /proc/sys/kernel/random/uuid)"
  XHTTP_PATH="/$(openssl rand -hex 8)"
  SHORT_ID="$(openssl rand -hex 8)"

  local keys
  keys="$(xray x25519)"
  PRIVATE_KEY="$(awk '/Private/{print $3}' <<<"$keys")"
  PUBLIC_KEY="$(awk '/Public/{print $3}' <<<"$keys")"

  if [[ -z "$PRIVATE_KEY" || -z "$PUBLIC_KEY" ]]; then
    red "xray x25519 生成失败"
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

=== VLESS URI ===
$uri

=== Client JSON ===
$CLIENT_JSON
EOF
}

show_node_info() {
  if ! load_state; then
    red "未检测到安装记录"
    return
  fi

  if [[ ! -f "$CLIENT_JSON" || ! -f "$SHARE_TXT" ]]; then
    build_client_files
  fi

  cyan "================ 节点信息 ================"
  cat "$SHARE_TXT"
  echo
  cyan "浏览器访问伪装站： https://${DOMAIN}/"
  cyan "========================================"
}

show_status() {
  local xray_status nginx_status
  xray_status="$(systemctl is-active xray 2>/dev/null || true)"
  nginx_status="$(systemctl is-active nginx 2>/dev/null || true)"

  echo "version: ${VERSION}"
  echo "xray : ${xray_status:-unknown}"
  echo "nginx: ${nginx_status:-unknown}"
  echo

  if command -v xray >/dev/null 2>&1; then
    echo "xray version:"
    xray version | head -n 1 || true
    echo
  fi

  echo "监听端口："
  ss -ltnp | grep -E "(:|\\])(80|443|${TARGET_PORT})\\b" || true
  echo

  if [[ -d "$BACKUP_ROOT" ]]; then
    echo "备份目录:"
    ls -1 "$BACKUP_ROOT" 2>/dev/null || true
  fi
}

restart_services() {
  if ! load_state; then
    red "未检测到安装记录"
    return
  fi

  systemctl restart nginx
  systemctl restart xray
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
}

full_install() {
  require_root

  clear
  cyan "========== 全新安装 / 重装 =========="
  read -r -p "请输入域名: " DOMAIN
  read -r -p "请输入邮箱: " EMAIL

  if [[ -z "${DOMAIN}" || -z "${EMAIL}" ]]; then
    red "域名和邮箱不能为空"
    return
  fi

  yellow "警告：此操作会覆盖 ${XRAY_CFG}"
  yellow "同时会写入 ${NGINX_CFG}"
  read -r -p "确认继续？[y/N]: " ans
  [[ "$ans" =~ ^[Yy]$ ]] || return

  backup_existing_files
  stop_all_related
  check_ports_before_install
  install_packages
  install_xray
  install_acme
  generate_keys_and_ids
  write_fake_site
  issue_cert
  write_nginx_conf
  write_xray_config
  save_state
  build_client_files

  green "安装完成"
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
    return
  fi

  "$ACME_SH" --renew -d "$DOMAIN" --ecc --force
  "$ACME_SH" --install-cert -d "$DOMAIN" --ecc \
    --fullchain-file "${SSL_DIR}/fullchain.cer" \
    --key-file "${SSL_DIR}/private.key" \
    --reloadcmd "systemctl reload nginx || true"

  systemctl restart nginx
  green "证书已续签 / 重装完成"
}

uninstall_all() {
  require_root

  yellow "将删除本脚本生成的 xray/nginx 配置与伪装站文件"
  yellow "不会自动卸载 xray/nginx 软件包"
  read -r -p "确认卸载？[y/N]: " ans
  [[ "$ans" =~ ^[Yy]$ ]] || return

  if load_state; then
    if [[ -x "$ACME_SH" ]]; then
      "$ACME_SH" --remove -d "$DOMAIN" --ecc >/dev/null 2>&1 || true
    fi
  fi

  systemctl stop xray 2>/dev/null || true
  systemctl stop nginx 2>/dev/null || true

  rm -f "$XRAY_CFG" "$NGINX_CFG" "$CLIENT_JSON" "$SHARE_TXT"
  rm -rf "$WEB_ROOT" "$SSL_DIR" "$STATE_DIR"

  green "卸载完成（仅清理本脚本生成内容）"
}

show_help() {
  cat <<'EOF'
Usage:
  ./scripts/install.sh

This script opens an interactive menu for:
  1) Full install / reinstall
  2) Renew certificate
  3) Show node info
  4) Show service status
  5) Restart services
  6) Show logs
  7) Uninstall
EOF
}

menu() {
  while true; do
    clear
    cat <<EOF
=============================================
   VLESS + XHTTP + REALITY 偷自己域名 菜单版
              （v${VERSION} / 当前不含 ENC）
=============================================
1) 全新安装 / 重装
2) 重签 / 续签证书
3) 查看节点信息
4) 查看服务状态
5) 重启服务
6) 查看日志
7) 卸载
0) 退出
=============================================
EOF
    read -r -p "请选择 [0-7]: " choice
    case "$choice" in
      1) full_install; pause ;;
      2) renew_cert; pause ;;
      3) show_node_info; pause ;;
      4) show_status; pause ;;
      5) restart_services; pause ;;
      6) show_logs; pause ;;
      7) uninstall_all; pause ;;
      0) exit 0 ;;
      *) yellow "无效选项"; pause ;;
    esac
  done
}

main() {
  require_root
  require_supported_os

  case "${1:-menu}" in
    -h|--help|help)
      show_help
      ;;
    menu)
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
