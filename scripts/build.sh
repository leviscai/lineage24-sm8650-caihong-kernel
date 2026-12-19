#!/usr/bin/env bash
# ==============================================================================
# Unified Fast-Build Script for LineageOS 24+ SM8650 (OnePlus Pad 2 / caihong)
# Builds GKI 6.1 kernel Image with Official KernelSU + Droidspaces (kABI-safe).
# Works both in GitHub Actions and locally on Linux.
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# Configurable environment variables (LineageOS 24+ / Official KernelSU defaults)
LINEAGE_BRANCH="${LINEAGE_BRANCH:-lineage-24.0}"
CUSTOM_REF="${CUSTOM_REF:-}"
KSU_REF="${KSU_REF:-main}"
KABI_PATCH="${KABI_PATCH:-001.GKI-below-6.12-fix_sysvipc_kabi_6_7_8.patch}"
LTO_MODE="${LTO_MODE:-thin}"            # thin | none
USE_CCACHE="${USE_CCACHE:-1}"

WORK_DIR="${WORK_DIR:-$REPO_ROOT/work}"
TOOLCHAIN_DIR="${TOOLCHAIN_DIR:-$WORK_DIR/toolchain}"
KERNEL_DIR="$WORK_DIR/sm8650"
MODULES_DIR="$WORK_DIR/sm8650-modules"
OUT_DIR="$KERNEL_DIR/out"

KERNEL_REPO="https://github.com/LineageOS/android_kernel_oneplus_sm8650.git"
MODULES_REPO="https://github.com/LineageOS/android_kernel_oneplus_sm8650-modules.git"

mkdir -p "$WORK_DIR"

# 1. Toolchain setup
"$SCRIPT_DIR/setup_toolchain.sh" "$TOOLCHAIN_DIR"
export PATH="$TOOLCHAIN_DIR/bin:$PATH"

# 2. Clone LineageOS 24+ kernel & companion modules repo (required for Kconfig symlinks)
clone_or_update() {
  local repo="$1"
  local dest="$2"
  local branch="$3"
  local ref="$4"

  if [ -d "$dest/.git" ]; then
    echo "[source] Reusing existing checkout at $dest"
    return
  fi

  if [ -n "$ref" ]; then
    echo "[source] Cloning $repo (custom ref: $ref)..."
    git clone --depth=1 --branch "$branch" "$repo" "$dest" || git clone --depth=1 "$repo" "$dest"
    git -C "$dest" fetch --depth=1 origin "$ref"
    git -C "$dest" checkout FETCH_HEAD
  else
    echo "[source] Cloning $repo (branch: $branch)..."
    git clone --depth=1 --branch "$branch" "$repo" "$dest"
  fi
}

clone_or_update "$KERNEL_REPO" "$KERNEL_DIR" "$LINEAGE_BRANCH" "$CUSTOM_REF"
# Companion sm8650-modules must live beside sm8650 so relative Kconfig symlinks resolve
clone_or_update "$MODULES_REPO" "$MODULES_DIR" "$LINEAGE_BRANCH" ""

# 3. Clean kernel version string (remove -dirty & disable LOCALVERSION_AUTO)
DEFCONFIG="$KERNEL_DIR/arch/arm64/configs/gki_defconfig"
if [ -f "$KERNEL_DIR/scripts/setlocalversion" ]; then
  sed -i 's/-dirty//g' "$KERNEL_DIR/scripts/setlocalversion"
fi
if grep -qE "^CONFIG_LOCALVERSION_AUTO=y$" "$DEFCONFIG"; then
  sed -i 's/^CONFIG_LOCALVERSION_AUTO=y$/# CONFIG_LOCALVERSION_AUTO is not set/' "$DEFCONFIG"
fi

# 4. Apply Droidspaces kABI patch + all ABI-safe GKI options
KABI_PATCH="$KABI_PATCH" "$SCRIPT_DIR/apply_droidspaces.sh" "$KERNEL_DIR" "$REPO_ROOT/config/droidspaces.conf"

# 5. Integrate Official KernelSU (tiann/KernelSU)
KSU_REF="$KSU_REF" "$SCRIPT_DIR/setup_ksu.sh" "$KERNEL_DIR"

# 6. Configure LTO mode in gki_defconfig
if [ "$LTO_MODE" = "none" ]; then
  echo "[build] Configuring LTO=none for faster build..."
  sed -i -E 's/^CONFIG_LTO_CLANG_THIN=y$/# CONFIG_LTO_CLANG_THIN is not set/' "$DEFCONFIG"
  sed -i -E 's/^CONFIG_LTO_CLANG_FULL=y$/# CONFIG_LTO_CLANG_FULL is not set/' "$DEFCONFIG"
  if grep -qE "^(# )?CONFIG_LTO_NONE" "$DEFCONFIG"; then
    sed -i -E 's|^(# )?CONFIG_LTO_NONE.*|CONFIG_LTO_NONE=y|' "$DEFCONFIG"
  else
    echo "CONFIG_LTO_NONE=y" >> "$DEFCONFIG"
  fi
else
  echo "[build] Configuring LTO=thin (GKI standard)..."
  sed -i -E 's/^CONFIG_LTO_CLANG_FULL=y$/# CONFIG_LTO_CLANG_FULL is not set/' "$DEFCONFIG"
  sed -i -E 's/^CONFIG_LTO_NONE=y$/# CONFIG_LTO_NONE is not set/' "$DEFCONFIG"
  if grep -qE "^(# )?CONFIG_LTO_CLANG_THIN" "$DEFCONFIG"; then
    sed -i -E 's|^(# )?CONFIG_LTO_CLANG_THIN.*|CONFIG_LTO_CLANG_THIN=y|' "$DEFCONFIG"
  else
    echo "CONFIG_LTO_CLANG_THIN=y" >> "$DEFCONFIG"
  fi
fi

# 7. Prepare make flags
MAKE_ARGS=(
  -C "$KERNEL_DIR"
  O="$OUT_DIR"
  ARCH=arm64
  LLVM=1
  LLVM_IAS=1
  CROSS_COMPILE=aarch64-linux-gnu-
  DEPMOD=depmod
)

if [ "$USE_CCACHE" = "1" ] && command -v ccache >/dev/null 2>&1; then
  MAKE_ARGS+=(CC="ccache clang")
  ccache -z || true
fi

# Build exact LineageOS SM8650 Oplus defconfig target list
DEFCONFIG_TARGETS=("gki_defconfig")
if [ -f "$KERNEL_DIR/arch/arm64/configs/vendor/pineapple_GKI.config" ]; then
  DEFCONFIG_TARGETS+=("vendor/pineapple_GKI.config")
fi
if [ -f "$KERNEL_DIR/arch/arm64/configs/vendor/oplus/pineapple_GKI.config" ]; then
  DEFCONFIG_TARGETS+=("vendor/oplus/pineapple_GKI.config")
fi

echo "[build] Generating .config from: ${DEFCONFIG_TARGETS[*]}"
make "${MAKE_ARGS[@]}" "${DEFCONFIG_TARGETS[@]}"

# 8. Verify critical Droidspaces & KernelSU options landed in out/.config
echo "[build] Verifying Droidspaces & KernelSU config flags in out/.config:"
for flag in CONFIG_SYSVIPC CONFIG_POSIX_MQUEUE CONFIG_IPC_NS CONFIG_PID_NS \
            CONFIG_DEVTMPFS CONFIG_USER_NS CONFIG_NETFILTER_XT_MATCH_ADDRTYPE \
            CONFIG_IP6_NF_NAT CONFIG_IP6_NF_TARGET_MASQUERADE CONFIG_MACVLAN \
            CONFIG_IP_SET CONFIG_TMPFS_XATTR CONFIG_KSU; do
  grep -E "^(# )?${flag}(=.*| is not set)$" "$OUT_DIR/.config" || echo "  [missing] $flag"
done

# Sanity check: ensure kABI-breaking cgroup/cfs flags remain disabled
for bad_flag in CONFIG_CFS_BANDWIDTH CONFIG_CGROUP_PIDS; do
  if grep -qE "^${bad_flag}=y$" "$OUT_DIR/.config"; then
    echo "[build] WARNING: $bad_flag=y detected! This breaks GKI kABI unless vendor modules are rebuilt." >&2
  fi
done

# 9. Compile kernel Image
JOBS="$(nproc)"
echo "[build] Compiling Image using $JOBS threads..."
make "${MAKE_ARGS[@]}" -j"$JOBS" Image

if [ "$USE_CCACHE" = "1" ] && command -v ccache >/dev/null 2>&1; then
  ccache -s || true
fi

KERNEL_RELEASE="$(make -s "${MAKE_ARGS[@]}" kernelrelease)"
IMAGE_PATH="$OUT_DIR/arch/arm64/boot/Image"

if [ ! -f "$IMAGE_PATH" ]; then
  echo "[build] ERROR: Kernel Image not found at $IMAGE_PATH" >&2
  exit 1
fi

echo "[build] Success! Kernel release: $KERNEL_RELEASE"
echo "[build] Image: $IMAGE_PATH ($(du -h "$IMAGE_PATH" | awk '{print $1}'))"

# Export metadata for GitHub Actions / pack_anykernel.sh
mkdir -p "$WORK_DIR"
cat > "$WORK_DIR/build_meta.env" <<EOF
KERNEL_RELEASE=${KERNEL_RELEASE}
IMAGE_PATH=${IMAGE_PATH}
LINEAGE_BRANCH=${LINEAGE_BRANCH}
KSU_REF=${KSU_REF}
LTO_MODE=${LTO_MODE}
EOF
