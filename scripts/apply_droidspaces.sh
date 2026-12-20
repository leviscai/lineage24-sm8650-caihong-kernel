#!/usr/bin/env bash
# ==============================================================================
# Applies Droidspaces kABI padding patch (GKI 6.1) and enables all ABI-safe
# Droidspaces options in-place in arch/arm64/configs/$DEFCONFIG_BASE.
# Reference: https://github.com/ravindu644/Droidspaces-OSS
# ==============================================================================
set -euo pipefail

LOG_TAG="droidspaces"
# shellcheck source=scripts/lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
load_device_conf

KERNEL_DIR="${1:?Usage: $0 <kernel_dir> [config_file]}"
CONFIG_FILE="${2:-$REPO_ROOT/config/droidspaces.conf}"
DEFCONFIG="${TARGET_CONFIG:-$KERNEL_DIR/arch/arm64/configs/$DEFCONFIG_BASE}"

[ -f "$DEFCONFIG" ] || die "$DEFCONFIG not found."
[ -f "$CONFIG_FILE" ] || die "Config file $CONFIG_FILE not found."

# 1. Apply mandatory GKI kABI padding patch for SYSVIPC/IPC_NS/POSIX_MQUEUE
PATCH_URL="${KABI_PATCH_BASE_URL}/${KABI_PATCH}"
if ! apply_remote_patch "$KERNEL_DIR" "$PATCH_URL" "$KABI_PATCH" "${KABI_PATCH_SHA256:-}"; then
  die "Try selecting an alternative kABI padding slot (_1_2_3 or _3_4_5)."
fi

# 2. Apply Droidspaces options to target config
DEFCONFIG_LABEL="$(basename "$DEFCONFIG")"
log "Applying options from $CONFIG_FILE to $DEFCONFIG_LABEL..."
applied="$(apply_config_file "$DEFCONFIG" "$CONFIG_FILE")"
log "Updated/enabled $applied options in $DEFCONFIG_LABEL."
