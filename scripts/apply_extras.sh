#!/usr/bin/env bash
# ==============================================================================
# Applies audited kABI-safe extras from config/extras.conf to gki_defconfig
# and optionally integrates NTSync (root-only /dev/ntsync) for GKI 6.1.
# ==============================================================================
set -euo pipefail

KERNEL_DIR="${1:?Usage: $0 <kernel_dir> [extras_conf]}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
EXTRAS_CONF="${2:-$REPO_ROOT/config/extras.conf}"
ENABLE_NTSYNC="${ENABLE_NTSYNC:-1}"

DEFCONFIG="$KERNEL_DIR/arch/arm64/configs/gki_defconfig"

if [ ! -f "$DEFCONFIG" ]; then
  echo "[extras] ERROR: $DEFCONFIG not found." >&2
  exit 1
fi

set_defconfig_opt() {
  local key="$1"
  local val="$2"
  local file="$3"
  if grep -qE "^${key}=${val}$" "$file"; then
    return
  elif grep -qE "^(# )?${key}(=.*| is not set)$" "$file"; then
    sed -i -E "s|^(# )?${key}(=.*\| is not set)$|${key}=${val}|" "$file"
  else
    echo "${key}=${val}" >> "$file"
  fi
}

# 1. Apply all kABI-safe config-only options from extras.conf
if [ -f "$EXTRAS_CONF" ]; then
  echo "[extras] Applying options from $EXTRAS_CONF to gki_defconfig..."
  applied=0
  while IFS= read -r raw_line || [ -n "$raw_line" ]; do
    line="$(echo "$raw_line" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')"
    [[ -z "$line" || "$line" == \#* ]] && continue
    if [[ "$line" =~ ^(CONFIG_[A-Za-z0-9_]+)=(.+)$ ]]; then
      set_defconfig_opt "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "$DEFCONFIG"
      applied=$((applied + 1))
    fi
  done < "$EXTRAS_CONF"
  echo "[extras] Applied $applied extra options to gki_defconfig."
fi

# 2. Optional NTSync backport for GKI 6.1 (standard root-only /dev/ntsync)
if [ "$ENABLE_NTSYNC" = "1" ] || [ "$ENABLE_NTSYNC" = "true" ]; then
  NTSYNC_BASE_URL="https://github.com/WildKernels/kernel_patches/raw/main/common/ntsync/ntsync_base.patch"
  NTSYNC_COMPAT_URL="https://github.com/WildKernels/kernel_patches/raw/main/common/ntsync/ntsync_compat_android14-6.1.patch"

  TMP_DIR="$(mktemp -d ${TMPDIR:-/tmp}/ntsync-patches-XXXXXX)"
  trap 'rm -rf "$TMP_DIR"' EXIT

  echo "[extras] Downloading WildKernels NTSync patches for Android 14 / 6.1..."
  curl -fL --retry 3 --retry-delay 5 -o "$TMP_DIR/ntsync_base.patch" "$NTSYNC_BASE_URL"
  curl -fL --retry 3 --retry-delay 5 -o "$TMP_DIR/ntsync_compat_android14-6.1.patch" "$NTSYNC_COMPAT_URL"

  pushd "$KERNEL_DIR" >/dev/null
  for p in "$TMP_DIR/ntsync_base.patch" "$TMP_DIR/ntsync_compat_android14-6.1.patch"; do
    pname="$(basename "$p")"
    if patch -p1 --dry-run --silent < "$p" >/dev/null 2>&1; then
      echo "[extras] Applying $pname..."
      patch -p1 < "$p"
    elif patch -p1 -R --dry-run --silent < "$p" >/dev/null 2>&1; then
      echo "[extras] $pname already applied, skipping."
    else
      echo "[extras] ERROR: $pname failed dry-run against kernel tree." >&2
      exit 1
    fi
  done
  popd >/dev/null

  set_defconfig_opt "CONFIG_NTSYNC" "y" "$DEFCONFIG"
  echo "[extras] NTSync enabled (standard root-only /dev/ntsync)."
else
  echo "[extras] NTSync disabled (ENABLE_NTSYNC=$ENABLE_NTSYNC), skipping."
fi
