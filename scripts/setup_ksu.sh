#!/usr/bin/env bash
# ==============================================================================
# Integrates official KernelSU (tiann/KernelSU) into the kernel tree
# and applies required GKI 6.1 configuration flags.
# ==============================================================================
set -euo pipefail

LOG_TAG="ksu"
# shellcheck source=scripts/lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
load_device_conf

KERNEL_DIR="${1:?Usage: $0 <kernel_dir>}"
DEFCONFIG="${TARGET_CONFIG:-$KERNEL_DIR/arch/arm64/configs/$DEFCONFIG_BASE}"

[ -f "$DEFCONFIG" ] || die "$DEFCONFIG not found."

TMP_SETUP="$(mktemp "${TMPDIR:-/tmp}/ksu-setup-XXXXXX.sh")"
trap 'rm -f "$TMP_SETUP"' EXIT

SETUP_URL="${KSU_RAW_BASE}/${KSU_REF}/kernel/setup.sh"
log "Downloading official KernelSU setup.sh (ref: $KSU_REF)..."
curl -fLSs --connect-timeout 15 --max-time 120 --retry 3 --retry-delay 5 -o "$TMP_SETUP" "$SETUP_URL"
[ -s "$TMP_SETUP" ] || die "Downloaded KernelSU setup.sh is empty."

pushd "$KERNEL_DIR" >/dev/null
rm -rf KernelSU
log "Integrating KernelSU (ref: $KSU_REF)..."
bash "$TMP_SETUP" "$KSU_REF"

# Remove GKI protected exports so Wi-Fi/BT/vendor modules load cleanly on GKI 6.1
shopt -s nullglob
protected_exports=(android/abi_gki_protected_exports_*)
shopt -u nullglob
if [ "${#protected_exports[@]}" -gt 0 ]; then
  log "Removing ${protected_exports[*]}..."
  rm -f "${protected_exports[@]}"
fi
popd >/dev/null

log "Enabling KernelSU & Kprobes options in $(basename "$DEFCONFIG")..."
set_defconfig_opt "$DEFCONFIG" "CONFIG_KSU" "y"
set_defconfig_opt "$DEFCONFIG" "CONFIG_KPROBES" "y"
set_defconfig_opt "$DEFCONFIG" "CONFIG_KPROBE_EVENTS" "y"
set_defconfig_opt "$DEFCONFIG" "CONFIG_OVERLAY_FS" "y"

log "Official KernelSU integration complete."
