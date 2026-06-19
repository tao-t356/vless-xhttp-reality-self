#!/usr/bin/env bash
set -Eeuo pipefail

APP_NAME="vless-xhttp-reality-self"
RELEASE_REPO="${RELEASE_REPO:-tao-t356/vless-xhttp-reality-self}"
VERSION="${VERSION:-latest}"
INSTALL_DIR="${INSTALL_DIR:-/usr/local/bin}"

red() { printf '\033[0;31m%s\033[0m\n' "$*" >&2; }
green() { printf '\033[0;32m%s\033[0m\n' "$*"; }
yellow() { printf '\033[1;33m%s\033[0m\n' "$*"; }

require_root() {
  if [[ "$(id -u)" != "0" ]]; then
    red "请以 root 运行：sudo bash install.sh"
    exit 1
  fi
}

detect_arch() {
  case "$(uname -m)" in
    x86_64|amd64) printf 'amd64' ;;
    aarch64|arm64) printf 'arm64' ;;
    armv7l|armv7) printf 'armv7' ;;
    *) red "暂不支持当前 CPU 架构: $(uname -m)"; exit 1 ;;
  esac
}

download_url() {
  local asset="$1"
  if [[ "$VERSION" == "latest" ]]; then
    printf 'https://github.com/%s/releases/latest/download/%s' "$RELEASE_REPO" "$asset"
  else
    printf 'https://github.com/%s/releases/download/%s/%s' "$RELEASE_REPO" "$VERSION" "$asset"
  fi
}

curl_download() {
  local url="$1" output="$2"
  local headers=()
  if [[ -n "${GITHUB_TOKEN:-}" ]]; then
    headers=(-H "Authorization: Bearer ${GITHUB_TOKEN}")
  fi
  curl -fL --connect-timeout 15 --retry 3 --retry-delay 2 "${headers[@]}" "$url" -o "$output"
}

main() {
  require_root

  local arch asset tmp archive checksum_url checksum_file
  arch="$(detect_arch)"
  asset="${APP_NAME}_linux_${arch}.tar.gz"
  tmp="$(mktemp -d)"
  archive="${tmp}/${asset}"
  checksum_file="${archive}.sha256"

  yellow "正在下载 ${APP_NAME} 二进制包: ${RELEASE_REPO} ${VERSION} linux/${arch}"
  curl_download "$(download_url "$asset")" "$archive"

  checksum_url="$(download_url "${asset}.sha256")"
  if curl_download "$checksum_url" "$checksum_file" 2>/dev/null; then
    (cd "$tmp" && sha256sum -c "${asset}.sha256")
  else
    yellow "未找到校验文件 ${asset}.sha256，跳过 SHA256 校验。"
  fi

  tar -xzf "$archive" -C "$tmp"
  if [[ ! -x "${tmp}/bin/${APP_NAME}" ]]; then
    red "发布包缺少 bin/${APP_NAME}"
    exit 1
  fi

  install -d -m 0755 "$INSTALL_DIR"
  install -m 0755 "${tmp}/bin/${APP_NAME}" "${INSTALL_DIR}/${APP_NAME}"
  if [[ -x "${tmp}/bin/${APP_NAME}-vpngate-top20" ]]; then
    install -m 0755 "${tmp}/bin/${APP_NAME}-vpngate-top20" "${INSTALL_DIR}/${APP_NAME}-vpngate-top20"
  fi

  rm -rf "$tmp"
  green "安装完成：${INSTALL_DIR}/${APP_NAME}"
  echo
  "${INSTALL_DIR}/${APP_NAME}" menu
}

main "$@"
