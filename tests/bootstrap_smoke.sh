#!/usr/bin/env bash
set -Eeuo pipefail

repo="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
app=vless-xhttp-reality-self
asset="${app}_linux_amd64.tar.gz"

if [[ "${1:-}" == --fixture ]]; then
  fixture="$2"
  export INSTALL_DIR="$3/entrypoints" INSTALL_ROOT="$3/installed" LOCK_FILE="$3/bootstrap.lock"
  export PUBLIC_REPO=offline/test RELEASE_REPO=offline/test RELEASE_VERSION=latest
  export ASSET_BASE='https://offline.invalid'
  unset GITHUB_TOKEN GH_TOKEN TOKEN
  # Load the production bootstrap, then replace only its external boundaries.
  [[ "$(tail -n 1 "$repo/install.sh")" == 'main "$@"' ]]
  source <(sed '$d' "$repo/install.sh")
  id() { [[ "$*" == '-u' ]] && printf '0\n'; }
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
  # Keep the sandbox path outside main's (and env's) positional arguments.
  sandbox="$3"
  env() {
    [[ "${*: -2}" == "$INSTALL_DIR/$app menu" ]] || return 1
    printf 'menu\n' >> "$sandbox/menu-calls"
  }
  main
  exit
fi

dist="$(cd -- "${1:-$repo/dist}" && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf -- "$scratch"' EXIT

(cd -- "$dist" && sha256sum --check -- "$asset.sha256")
version="$(tar -xOzf "$dist/$asset" VERSION)"
good="$scratch/good"
mkdir -- "$good"
export MSYS=winsymlinks:nativestrict
"$BASH" "$0" --fixture "$dist" "$good"
[[ -L "$good/entrypoints/$app" && -L "$good/entrypoints/$app-egress-pool" ]]
[[ -L "$good/installed/current" && "$(cat "$good/installed/current/VERSION")" == "$version" ]]
[[ "$("$BASH" "$good/entrypoints/$app" --version)" == "$app $version" ]]
cmp -- "$good/entrypoints/$app-egress-pool" "$dist/$app-egress-pool-linux-amd64"

"$BASH" "$0" --fixture "$dist" "$good"
printf 'damaged\n' > "$good/installed/$version/bin/$app-egress-pool"
"$BASH" "$0" --fixture "$dist" "$good"
cmp -- "$good/entrypoints/$app-egress-pool" "$dist/$app-egress-pool-linux-amd64"
[[ "$(wc -l < "$good/menu-calls")" -eq 3 ]]

reject() {
  local label="$1" fixture="$2" failed="$scratch/$1"
  mkdir -- "$failed"
  if "$BASH" "$0" --fixture "$fixture" "$failed" > "$failed/log" 2>&1; then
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
printf 'Bootstrap smoke passed: install, same-version reinstall, repair, checksum and layout rejection.\n'
