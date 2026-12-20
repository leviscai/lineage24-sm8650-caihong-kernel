#!/usr/bin/env bash
# ==============================================================================
# Applies Droidspaces kABI padding patch (for GKI 6.1) and enables all ABI-safe
# Droidspaces options in-place in arch/arm64/configs/gki_defconfig.
# Reference: https://github.com/ravindu644/Droidspaces-OSS
# ==============================================================================
set -euo pipefail

KERNEL_DIR="${1:?Usage: $0 <kernel_dir> [config_file]}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
CONFIG_FILE="${2:-$REPO_ROOT/config/droidspaces.conf}"

KABI_PATCH="${KABI_PATCH:-001.GKI-below-6.12-fix_sysvipc_kabi_6_7_8.patch}"
PATCH_URL="https://raw.githubusercontent.com/ravindu644/Droidspaces-OSS/main/Documentation/resources/kernel-patches/GKI/below-kernel-6.12/${KABI_PATCH}"
DEFCONFIG="$KERNEL_DIR/arch/arm64/configs/gki_defconfig"

if [ ! -f "$DEFCONFIG" ]; then
  echo "[droidspaces] ERROR: $DEFCONFIG not found." >&2
  exit 1
fi

if [ ! -f "$CONFIG_FILE" ]; then
  echo "[droidspaces] ERROR: Config file $CONFIG_FILE not found." >&2
  exit 1
fi

# 1. Fetch and apply mandatory GKI kABI padding patch for SYSVIPC/IPC_NS/POSIX_MQUEUE
TMP_PATCH="$(mktemp ${TMPDIR:-/tmp}/droidspaces-kabi-XXXXXX.patch)"
trap 'rm -f "$TMP_PATCH"' EXIT

echo "[droidspaces] Downloading kABI patch: $KABI_PATCH"
curl -fL --retry 3 --retry-delay 5 -o "$TMP_PATCH" "$PATCH_URL"

pushd "$KERNEL_DIR" >/dev/null
if patch -p1 --dry-run --silent < "$TMP_PATCH" >/dev/null 2>&1; then
  echo "[droidspaces] Applying kABI patch..."
  patch -p1 < "$TMP_PATCH"
elif patch -p1 -R --dry-run --silent < "$TMP_PATCH" >/dev/null 2>&1; then
  echo "[droidspaces] kABI patch already applied, skipping."
else
  echo "[droidspaces] ERROR: kABI patch ($KABI_PATCH) failed dry-run against kernel tree." >&2
  echo "[droidspaces] Try selecting an alternative padding slot (_1_2_3 or _3_4_5)." >&2
  exit 1
fi
popd >/dev/null

# 2. Edit gki_defconfig in-place (required by Droidspaces GKI guide)
echo "[droidspaces] Applying options from $CONFIG_FILE to gki_defconfig..."
applied=0
while IFS= read -r raw_line || [ -n "$raw_line" ]; do
  line="$(echo "$raw_line" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')"
  # Skip comments and empty lines
  [[ -z "$line" || "$line" == \#* ]] && continue

  if [[ "$line" =~ ^(CONFIG_[A-Za-z0-9_]+)=(.+)$ ]]; then
    key="${BASH_REMATCH[1]}"
    val="${BASH_REMATCH[2]}"
    if grep -qE "^${key}=${val}$" "$DEFCONFIG"; then
      continue
    elif grep -qE "^(# )?${key}(=.*| is not set)$" "$DEFCONFIG"; then
      sed -i -E "s|^(# )?${key}(=.*\| is not set)$|${key}=${val}|" "$DEFCONFIG"
    else
      echo "${key}=${val}" >> "$DEFCONFIG"
    fi
    applied=$((applied + 1))
  fi
done < "$CONFIG_FILE"

echo "[droidspaces] Updated/enabled $applied options in gki_defconfig."
