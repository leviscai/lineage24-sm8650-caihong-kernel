#!/usr/bin/env bash
# ==============================================================================
# Applies audited kABI-safe extras from config/extras.conf to defconfig
# and optionally integrates NTSync (root-only /dev/ntsync) for GKI 6.1.
# ==============================================================================
set -euo pipefail

LOG_TAG="extras"
# shellcheck source=scripts/lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
load_device_conf

KERNEL_DIR="${1:?Usage: $0 <kernel_dir> [extras_conf]}"
EXTRAS_CONF="${2:-$REPO_ROOT/config/extras.conf}"
ENABLE_NTSYNC="${ENABLE_NTSYNC:-1}"
DEFCONFIG="${TARGET_CONFIG:-$KERNEL_DIR/arch/arm64/configs/$DEFCONFIG_BASE}"

[ -f "$DEFCONFIG" ] || die "$DEFCONFIG not found."

# 1. Apply all kABI-safe config-only options from extras.conf
DEFCONFIG_LABEL="$(basename "$DEFCONFIG")"
if [ -f "$EXTRAS_CONF" ]; then
  log "Applying options from $EXTRAS_CONF to $DEFCONFIG_LABEL..."
  applied="$(apply_config_file "$DEFCONFIG" "$EXTRAS_CONF")"
  log "Applied $applied extra options to $DEFCONFIG_LABEL."
fi

# 2. Optional NTSync backport for GKI 6.1 (standard root-only /dev/ntsync)
if is_true "$ENABLE_NTSYNC"; then
  apply_remote_patch "$KERNEL_DIR" "$NTSYNC_BASE_URL" "ntsync_base.patch" "${NTSYNC_BASE_SHA256:-}"
  apply_remote_patch "$KERNEL_DIR" "$NTSYNC_COMPAT_URL" "ntsync_compat_android14-6.1.patch" "${NTSYNC_COMPAT_SHA256:-}"
  set_defconfig_opt "$DEFCONFIG" "CONFIG_NTSYNC" "y"
  log "NTSync enabled (standard root-only /dev/ntsync)."
else
  log "NTSync disabled (ENABLE_NTSYNC=$ENABLE_NTSYNC), skipping."
fi
