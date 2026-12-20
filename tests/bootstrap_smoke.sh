#!/usr/bin/env bash
set -Eeuo pipefail

repo="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
app=vless-xhttp-reality-self
fixture_arch="${TEST_ARCH:-amd64}"
asset="${app}_linux_${fixture_arch}.tar.gz"

if [[ "${1:-}" == --fixture ]]; then
  fixture="$2"
  sandbox="$3"
  shift 3
  export INSTALL_DIR="$sandbox/entrypoints" INSTALL_ROOT="$sandbox/installed" LOCK_FILE="$sandbox/bootstrap.lock"
  export PUBLIC_REPO=offline/test RELEASE_REPO=offline/test RELEASE_VERSION=latest
  export ASSET_BASE='https://offline.invalid'
  unset GITHUB_TOKEN GH_TOKEN TOKEN
  # Load the production bootstrap, then replace only its external boundaries.
  [[ "$(tail -n 1 "$repo/install.sh")" == 'main "$@"' ]]
  # shellcheck disable=SC1090
  source <(sed '$d' "$repo/install.sh")
  id() { [[ "$*" == '-u' ]] && printf '0\n'; }
  uname() {
    case "$*" in
      -s) printf 'Linux\n' ;;
      -m)
        case "$fixture_arch" in
          arm64) printf 'aarch64\n' ;;
          armv7) printf 'armv7l\n' ;;
          *) printf 'x86_64\n' ;;
        esac
        ;;
      *) command uname "$@" ;;
    esac
  }
  curl() {
    local source_name='' dest=''
    while (($#)); do
      case "$1" in
        https://offline.invalid/*) source_name="${1##*/}" ;;
        -o) dest="$2"; shift ;;
      esac
      shift
    done
    [[ "$source_name" == "$asset" || "$source_name" == "$asset.sha256" ]] || return 1
    [[ -n "$dest" ]] && cp -- "$fixture/$source_name" "$dest"
  }
  if ! command -v flock >/dev/null; then
    # Git Bash does not ship util-linux; CI uses Linux's real flock.
    flock() { [[ "$*" == '-n 198' ]]; }
  fi
  env() {
    printf '%s\n' "${*: -2}" >> "$sandbox/menu-calls"
  }
  main "$@"
  exit
fi

dist="$(cd -- "${1:-$repo/dist}" && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf -- "$scratch"' EXIT

(cd -- "$dist" && sha256sum --check -- "$asset.sha256")
version="$(tar -xOzf "$dist/$asset" VERSION)"
good="$scratch/good"
mkdir -- "$good"
if [[ "$(uname -s)" == MINGW* || "$(uname -s)" == MSYS* ]]; then
  if MSYS=winsymlinks:nativestrict ln -s "$good" "$scratch/.symtest" 2>/dev/null; then
    rm -f -- "$scratch/.symtest"
    export MSYS=winsymlinks:nativestrict
  else
    export MSYS=winsymlinks:sys
  fi
fi
"$BASH" "$0" --fixture "$dist" "$good" menu
[[ -L "$good/entrypoints/$app" && -L "$good/entrypoints/$app-egress-pool" ]]
[[ -L "$good/installed/current" && "$(cat "$good/installed/current/VERSION")" == "$version" ]]
[[ "$("$BASH" "$good/entrypoints/$app" --version)" == "$app $version" ]]
cmp -- "$good/entrypoints/$app-egress-pool" "$dist/$app-egress-pool-linux-${fixture_arch}"

"$BASH" "$0" --fixture "$dist" "$good" menu
printf 'damaged\n' > "$good/installed/$version/bin/$app-egress-pool"
"$BASH" "$0" --fixture "$dist" "$good" menu
cmp -- "$good/entrypoints/$app-egress-pool" "$dist/$app-egress-pool-linux-${fixture_arch}"
[[ "$(wc -l < "$good/menu-calls")" -eq 3 ]]

# Verify --no-menu skips launching interactive menu.
"$BASH" "$0" --fixture "$dist" "$good" --no-menu
[[ "$(wc -l < "$good/menu-calls")" -eq 3 ]]

# Verify arm64 install works out of the box.
arm64_dir="$scratch/arm64"
mkdir -- "$arm64_dir"
TEST_ARCH=arm64 "$BASH" "$0" --fixture "$dist" "$arm64_dir" --no-menu
[[ -L "$arm64_dir/entrypoints/$app" ]]
[[ "$("$BASH" "$arm64_dir/entrypoints/$app" --version)" == "$app $version" ]]

reject() {
  local label="$1" fixture="$2" failed="$scratch/$1"
  mkdir -- "$failed"
  if "$BASH" "$0" --fixture "$fixture" "$failed" menu > "$failed/log" 2>&1; then
    printf 'unexpected bootstrap success: %s\n' "$label" >&2
    return 1
  fi
  [[ ! -e "$failed/menu-calls" && ! -e "$failed/installed/current" ]]
}

mkdir -- "$scratch/bad-checksum" "$scratch/bad-layout"
cp -- "$dist/$asset" "$scratch/bad-checksum/$asset"
printf '%064d  %s\n' 0 "$asset" > "$scratch/bad-checksum/$asset.sha256"
reject checksum "$scratch/bad-checksum"
printf 'extra\n' > "$scratch/bad-layout/UNEXPECTED"
tar -czf "$scratch/bad-layout/$asset" -C "$scratch/bad-layout" UNEXPECTED
(cd -- "$scratch/bad-layout" && sha256sum -- "$asset" > "$asset.sha256")
reject layout "$scratch/bad-layout"
printf 'Bootstrap smoke passed: install, reinstall, repair, --no-menu, arm64, checksum and layout rejection.\n'
