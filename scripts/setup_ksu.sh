#!/usr/bin/env bash
# ==============================================================================
# Integrates official KernelSU (tiann/KernelSU) into the kernel tree
# and applies required GKI 6.1 configuration flags.
# ==============================================================================
set -euo pipefail

KERNEL_DIR="${1:?Usage: $0 <kernel_dir>}"
KSU_REF="${KSU_REF:-main}"   # official tiann/KernelSU branch or tag (default: main)

DEFCONFIG="$KERNEL_DIR/arch/arm64/configs/gki_defconfig"

set_defconfig_opt() {
  local opt="$1"
  local val="$2"
  local file="$3"
  if grep -qE "^(# )?${opt}(=.*| is not set)$" "$file"; then
    sed -i -E "s|^(# )?${opt}(=.*\| is not set)$|${opt}=${val}|" "$file"
  else
    echo "${opt}=${val}" >> "$file"
  fi
}

pushd "$KERNEL_DIR" >/dev/null

echo "[ksu] Integrating official tiann/KernelSU (ref: $KSU_REF)..."
curl -LSs "https://raw.githubusercontent.com/tiann/KernelSU/main/kernel/setup.sh" | bash -s "$KSU_REF"

# Remove GKI protected exports so Wi-Fi/BT/vendor modules load cleanly on GKI 6.1
if ls android/abi_gki_protected_exports_* >/dev/null 2>&1; then
  echo "[ksu] Removing android/abi_gki_protected_exports_*..."
  rm -f android/abi_gki_protected_exports_*
fi

popd >/dev/null

echo "[ksu] Enabling KernelSU & Kprobes options in $DEFCONFIG..."
set_defconfig_opt "CONFIG_KSU" "y" "$DEFCONFIG"
set_defconfig_opt "CONFIG_KPROBES" "y" "$DEFCONFIG"
set_defconfig_opt "CONFIG_HAVE_KPROBES" "y" "$DEFCONFIG"
set_defconfig_opt "CONFIG_KPROBE_EVENTS" "y" "$DEFCONFIG"
set_defconfig_opt "CONFIG_OVERLAY_FS" "y" "$DEFCONFIG"

echo "[ksu] Official KernelSU integration complete."
