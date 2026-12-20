#!/usr/bin/env bash
# ==============================================================================
# Modern Fast-Build Script for LineageOS 24+ SM8650 (OnePlus Pad 2 / caihong)
# Features:
#   - Parallel shallow clone of kernel & modules with optional commit pinning
#   - Deterministic SOURCE_DATE_EPOCH / KBUILD_BUILD_* metadata + ccache + ThinLTO
#   - Baseline .config.base diffconfig + silent =m fallback & =m->=y regression audit
#   - Fail-fast pahole (BTF), .config & kABI/Android guard before compilation starts
#   - Official KernelSU (tiann/KernelSU) + Droidspaces + Extras + NTSync
# ==============================================================================
set -euo pipefail

BUILD_START_TS="$(date +%s)"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# Configurable environment variables (LineageOS 24+ / Official KernelSU defaults)
LINEAGE_BRANCH="${LINEAGE_BRANCH:-lineage-24.0}"
KERNEL_REF="${KERNEL_REF:-}"
KSU_REF="${KSU_REF:-main}"
KABI_PATCH="${KABI_PATCH:-001.GKI-below-6.12-fix_sysvipc_kabi_6_7_8.patch}"
ENABLE_NTSYNC="${ENABLE_NTSYNC:-1}"
LTO_MODE="${LTO_MODE:-thin}"            # thin | full | none
ENABLE_O3="${ENABLE_O3:-0}"             # 1/true = -O3, 0/false = stock -O2
USE_CCACHE="${USE_CCACHE:-1}"

WORK_DIR="${WORK_DIR:-$REPO_ROOT/work}"
TOOLCHAIN_DIR="${TOOLCHAIN_DIR:-$WORK_DIR/toolchain}"
THINLTO_CACHE_DIR="${THINLTO_CACHE_DIR:-$REPO_ROOT/.thinlto-cache}"
KERNEL_DIR="$WORK_DIR/sm8650"
OUT_DIR="$KERNEL_DIR/out"

KERNEL_REPO="https://github.com/LineageOS/android_kernel_oneplus_sm8650.git"
MODULES_REPO="https://github.com/LineageOS/android_kernel_oneplus_sm8650-modules.git"

mkdir -p "$WORK_DIR"

# 1. Toolchain setup
"$SCRIPT_DIR/setup_toolchain.sh" "$TOOLCHAIN_DIR"
export PATH="$TOOLCHAIN_DIR/bin:$PATH"
CLANG_VERSION="$(clang --version | head -n 1 | tr -d '"\$')"

# 2. Clone LineageOS 24+ kernel & companion modules repo in parallel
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
    echo "[source] Cloning $repo (pinned ref: $ref)..."
    git clone --depth=1 --single-branch --branch "$branch" "$repo" "$dest" || git clone --depth=1 "$repo" "$dest"
    git -C "$dest" fetch --depth=1 origin "$ref"
    git -C "$dest" checkout FETCH_HEAD
  else
    echo "[source] Cloning $repo (branch: $branch)..."
    git clone --depth=1 --single-branch --branch "$branch" "$repo" "$dest"
  fi
}

clone_or_update "$KERNEL_REPO" "$KERNEL_DIR" "$LINEAGE_BRANCH" "$KERNEL_REF"
KERNEL_COMMIT="$(git -C "$KERNEL_DIR" rev-parse HEAD)"
MODULES_COMMIT="$(git ls-remote "$MODULES_REPO" "refs/heads/$LINEAGE_BRANCH" 2>/dev/null | awk '{print $1}' | head -n 1 || echo 'unknown')"
[ -z "$MODULES_COMMIT" ] && MODULES_COMMIT="unknown"
echo "[source] Kernel commit:  $KERNEL_COMMIT"
echo "[source] Modules HEAD:   $MODULES_COMMIT (reference only; prebuilt vendor_dlkm untouched)"

# Deterministic build environment (UTC locale, reproducible timestamps & archives)
export LC_ALL=C
export TZ=UTC
export SOURCE_DATE_EPOCH
SOURCE_DATE_EPOCH="$(git -C "$KERNEL_DIR" log -1 --format=%ct)"
export KBUILD_BUILD_TIMESTAMP
KBUILD_BUILD_TIMESTAMP="$(git -C "$KERNEL_DIR" log -1 --format=%cd --date=format-local:'%a %b %d %T %z %Y')"
export KBUILD_BUILD_USER="build-user"
export KBUILD_BUILD_HOST="build-host"
export KBUILD_BUILD_VERSION=1
export ZERO_AR_DATE=1

MAKE_ARGS=(
  -C "$KERNEL_DIR"
  O="$OUT_DIR"
  ARCH=arm64
  LLVM=1
  LLVM_IAS=1
  CROSS_COMPILE=aarch64-linux-gnu-
  DEPMOD=depmod
)

# Build exact LineageOS SM8650 Oplus defconfig target list
DEFCONFIG_TARGETS=("gki_defconfig")
if [ -f "$KERNEL_DIR/arch/arm64/configs/vendor/pineapple_GKI.config" ]; then
  DEFCONFIG_TARGETS+=("vendor/pineapple_GKI.config")
fi
if [ -f "$KERNEL_DIR/arch/arm64/configs/vendor/oplus/pineapple_GKI.config" ]; then
  DEFCONFIG_TARGETS+=("vendor/oplus/pineapple_GKI.config")
fi

# 3. Clean kernel version string & capture unmodified stock baseline .config.base
DEFCONFIG="$KERNEL_DIR/arch/arm64/configs/gki_defconfig"
if [ -f "$KERNEL_DIR/scripts/setlocalversion" ]; then
  sed -i 's/-dirty//g' "$KERNEL_DIR/scripts/setlocalversion"
fi
if grep -qE "^CONFIG_LOCALVERSION_AUTO=y$" "$DEFCONFIG"; then
  sed -i 's/^CONFIG_LOCALVERSION_AUTO=y$/# CONFIG_LOCALVERSION_AUTO is not set/' "$DEFCONFIG"
fi

echo "[build] Capturing stock baseline config.base from: ${DEFCONFIG_TARGETS[*]}"
make "${MAKE_ARGS[@]}" "${DEFCONFIG_TARGETS[@]}"
cp "$OUT_DIR/.config" "$WORK_DIR/config.base"

# 4. Apply Droidspaces kABI patch + all ABI-safe GKI options
KABI_PATCH="$KABI_PATCH" "$SCRIPT_DIR/apply_droidspaces.sh" "$KERNEL_DIR" "$REPO_ROOT/config/droidspaces.conf"

# 5. Apply audited kABI-safe extras + optional NTSync (root-only)
ENABLE_NTSYNC="$ENABLE_NTSYNC" "$SCRIPT_DIR/apply_extras.sh" "$KERNEL_DIR" "$REPO_ROOT/config/extras.conf"

# 6. Integrate Official KernelSU (tiann/KernelSU)
KSU_REF="$KSU_REF" "$SCRIPT_DIR/setup_ksu.sh" "$KERNEL_DIR"
KSU_COMMIT="$(git -C "$KERNEL_DIR/KernelSU" rev-parse HEAD 2>/dev/null || echo "$KSU_REF")"

# 7. Configure LTO mode in gki_defconfig
if [ "$LTO_MODE" = "none" ]; then
  echo "[build] Configuring LTO=none for faster test build..."
  sed -i -E 's/^CONFIG_LTO_CLANG_THIN=y$/# CONFIG_LTO_CLANG_THIN is not set/' "$DEFCONFIG"
  sed -i -E 's/^CONFIG_LTO_CLANG_FULL=y$/# CONFIG_LTO_CLANG_FULL is not set/' "$DEFCONFIG"
  if grep -qE "^(# )?CONFIG_LTO_NONE" "$DEFCONFIG"; then
    sed -i -E 's|^(# )?CONFIG_LTO_NONE.*|CONFIG_LTO_NONE=y|' "$DEFCONFIG"
  else
    echo "CONFIG_LTO_NONE=y" >> "$DEFCONFIG"
  fi
elif [ "$LTO_MODE" = "full" ]; then
  echo "[build] Configuring LTO=full (maximum optimization, slower link)..."
  sed -i -E 's/^CONFIG_LTO_CLANG_THIN=y$/# CONFIG_LTO_CLANG_THIN is not set/' "$DEFCONFIG"
  sed -i -E 's/^CONFIG_LTO_NONE=y$/# CONFIG_LTO_NONE is not set/' "$DEFCONFIG"
  if grep -qE "^(# )?CONFIG_LTO_CLANG_FULL" "$DEFCONFIG"; then
    sed -i -E 's|^(# )?CONFIG_LTO_CLANG_FULL.*|CONFIG_LTO_CLANG_FULL=y|' "$DEFCONFIG"
  else
    echo "CONFIG_LTO_CLANG_FULL=y" >> "$DEFCONFIG"
  fi
else
  echo "[build] Configuring LTO=thin (GKI standard) with ThinLTO cache..."
  sed -i -E 's/^CONFIG_LTO_CLANG_FULL=y$/# CONFIG_LTO_CLANG_FULL is not set/' "$DEFCONFIG"
  sed -i -E 's/^CONFIG_LTO_NONE=y$/# CONFIG_LTO_NONE is not set/' "$DEFCONFIG"
  if grep -qE "^(# )?CONFIG_LTO_CLANG_THIN" "$DEFCONFIG"; then
    sed -i -E 's|^(# )?CONFIG_LTO_CLANG_THIN.*|CONFIG_LTO_CLANG_THIN=y|' "$DEFCONFIG"
  else
    echo "CONFIG_LTO_CLANG_THIN=y" >> "$DEFCONFIG"
  fi
fi

# 8. Compiler optimization flags, ccache & ThinLTO cache wrapper
if [ "$ENABLE_O3" = "1" ] || [ "$ENABLE_O3" = "true" ]; then
  echo "[build] Compiler optimization: -O3 (via KCFLAGS)"
  export KCFLAGS="-O3"
else
  echo "[build] Compiler optimization: stock -O2"
fi

if [ "$USE_CCACHE" = "1" ] && command -v ccache >/dev/null 2>&1; then
  export CCACHE_BASEDIR="$WORK_DIR"
  export CCACHE_NOHASHDIR=1
  export CCACHE_COMPILERCHECK=content
  export CCACHE_COMPRESS=1
  export CCACHE_SLOPPINESS="pch_defines,time_macros,file_macro,include_file_mtime,include_file_ctime"
  MAKE_ARGS+=(CC="ccache clang")
  ccache -z || true
fi

if [ "$LTO_MODE" = "thin" ]; then
  mkdir -p "$THINLTO_CACHE_DIR"
  LD_WRAPPER="$WORK_DIR/ld-thinlto-wrapper.sh"
  cat > "$LD_WRAPPER" <<EOF
#!/usr/bin/env bash
for arg in "\$@"; do
  if [ "\$arg" = "--version" ] || [ "\$arg" = "-v" ] || [ "\$arg" = "-V" ]; then
    exec "${TOOLCHAIN_DIR}/bin/ld.lld" "\$@"
  fi
done
exec "${TOOLCHAIN_DIR}/bin/ld.lld" "\$@" \\
  --thinlto-cache-dir="${THINLTO_CACHE_DIR}" \\
  --thinlto-cache-policy="cache_size_bytes=1g:prune_after=168h" \\
  --thinlto-jobs="\$(nproc)"
EOF
  chmod +x "$LD_WRAPPER"
  MAKE_ARGS+=(LD="$LD_WRAPPER")
fi

echo "[build] Generating final .config from: ${DEFCONFIG_TARGETS[*]}"
make "${MAKE_ARGS[@]}" "${DEFCONFIG_TARGETS[@]}"

# Generate diffconfig against stock baseline
if [ -f "$KERNEL_DIR/scripts/diffconfig" ]; then
  python3 "$KERNEL_DIR/scripts/diffconfig" "$WORK_DIR/config.base" "$OUT_DIR/.config" > "$WORK_DIR/config.diff" || true
  echo "[build] Saved diffconfig ($(wc -l < "$WORK_DIR/config.diff") lines) to $WORK_DIR/config.diff"
fi

# 9. Fail-fast host tool (pahole), config, =m fallback & kABI verification BEFORE compilation
echo "[build] Running fail-fast pahole, config & kABI verification..."

if grep -qE "^CONFIG_DEBUG_INFO_BTF=y$" "$OUT_DIR/.config"; then
  if ! command -v pahole >/dev/null 2>&1; then
    echo "[build] ERROR: CONFIG_DEBUG_INFO_BTF=y requires 'pahole' (install package: dwarves)." >&2
    exit 1
  fi
  echo "  [OK] pahole available: $(pahole --version 2>/dev/null || echo 'installed')"
fi

SUMMARY_MD="$WORK_DIR/config_summary.md"
{
  echo "| Option | Status |"
  echo "| --- | --- |"
} > "$SUMMARY_MD"

MISSING_REQUIRED=0
REQUIRED_FLAGS=(
  CONFIG_SYSVIPC CONFIG_POSIX_MQUEUE CONFIG_IPC_NS CONFIG_PID_NS
  CONFIG_DEVTMPFS CONFIG_USER_NS CONFIG_NETFILTER_XT_MATCH_ADDRTYPE
  CONFIG_IP6_NF_NAT CONFIG_IP6_NF_TARGET_MASQUERADE CONFIG_MACVLAN
  CONFIG_KSU
)

if [ "$ENABLE_NTSYNC" = "1" ] || [ "$ENABLE_NTSYNC" = "true" ]; then
  REQUIRED_FLAGS+=(CONFIG_NTSYNC)
fi

EXTRA_FLAGS=(
  CONFIG_TCP_CONG_BBR CONFIG_NET_SCH_FQ CONFIG_DEFAULT_FQ CONFIG_NET_SCH_FQ_CODEL
  CONFIG_NET_SCH_CAKE CONFIG_IP_NF_TARGET_TTL CONFIG_WIREGUARD CONFIG_VXLAN CONFIG_IPVLAN
  CONFIG_FHANDLE CONFIG_BINFMT_MISC CONFIG_MQ_IOSCHED_KYBER CONFIG_IOSCHED_BFQ
  CONFIG_USB_UAS CONFIG_NLS_UTF8 CONFIG_NTFS3_FS CONFIG_BTRFS_FS CONFIG_EXFAT_FS
  CONFIG_SQUASHFS CONFIG_CIFS CONFIG_CRYPTO_BLAKE2B CONFIG_CRYPTO_XXHASH
  CONFIG_UHID CONFIG_INPUT_UINPUT
  CONFIG_LRU_GEN CONFIG_TRANSPARENT_HUGEPAGE CONFIG_DAMON_RECLAIM
)

for flag in "${REQUIRED_FLAGS[@]}"; do
  if grep -qE "^${flag}=y$" "$OUT_DIR/.config"; then
    echo "  [OK] $flag=y"
    echo "| \`${flag}\` | ✅ enabled |" >> "$SUMMARY_MD"
  else
    echo "  [FAIL] Required option missing: $flag" >&2
    echo "| \`${flag}\` | ❌ MISSING |" >> "$SUMMARY_MD"
    MISSING_REQUIRED=1
  fi
done

for flag in "${EXTRA_FLAGS[@]}"; do
  if grep -qE "^${flag}=y$" "$OUT_DIR/.config"; then
    echo "  [OK] $flag=y"
    echo "| \`${flag}\` | ✅ enabled |" >> "$SUMMARY_MD"
  elif grep -qE "^${flag}=m$" "$OUT_DIR/.config"; then
    echo "  [WARN] Optional extra resolved to =m (ignored in boot-only AnyKernel3): $flag"
    echo "| \`${flag}\` | ⚠️ resolved to \`=m\` |" >> "$SUMMARY_MD"
  else
    echo "  [WARN] Optional extra not set: $flag"
    echo "| \`${flag}\` | ⚠️ not set |" >> "$SUMMARY_MD"
  fi
done

# Audit all requested options for silent =m fallbacks and unexpected stock =m -> =y flips
python3 - "$WORK_DIR/config.base" "$OUT_DIR/.config" "$REPO_ROOT/config/droidspaces.conf" "$REPO_ROOT/config/extras.conf" "$SUMMARY_MD" <<'PYEOF'
import re
import sys

base_path, final_path, ds_path, ex_path, summary_path = sys.argv[1:6]

def parse_cfg(path):
    res = {}
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        for line in f:
            line = line.strip()
            m = re.match(r"^(CONFIG_[A-Za-z0-9_]+)=(.+)$", line)
            if m:
                res[m.group(1)] = m.group(2)
    return res

base_cfg = parse_cfg(base_path)
final_cfg = parse_cfg(final_path)
ds_req = parse_cfg(ds_path)
ex_req = parse_cfg(ex_path)

ds_mod = sorted(k for k, v in ds_req.items() if v == "y" and final_cfg.get(k) == "m")
ex_mod = sorted(k for k, v in ex_req.items() if v == "y" and final_cfg.get(k) == "m")
ex_missing = sorted(k for k, v in ex_req.items() if v == "y" and k not in final_cfg)

requested_y = {k for k, v in {**ds_req, **ex_req}.items() if v == "y"}
m_to_y_all = sorted(k for k, v in base_cfg.items() if v == "m" and final_cfg.get(k) == "y")
m_to_y_requested = [k for k in m_to_y_all if k in requested_y]
m_to_y_unexpected = [k for k in m_to_y_all if k not in requested_y]

with open(summary_path, "a", encoding="utf-8") as sf:
    if ds_mod:
        print(f"[build] ERROR: Droidspaces options resolved to =m: {', '.join(ds_mod)}", file=sys.stderr)
        sf.write(f"\n> ❌ **Droidspaces `=m` fallback:** `{'`, `'.join(ds_mod)}`\n")
        sys.exit(1)
    if ex_mod:
        print(f"[build] WARN: Extras options resolved to =m (unused in boot-only Image): {', '.join(ex_mod)}")
        sf.write(f"\n> ⚠️ **Extras resolved to `=m`:** `{'`, `'.join(ex_mod)}`\n")
    if ex_missing:
        print(f"[build] WARN: Extras options not enabled after defconfig: {', '.join(ex_missing)}")
    if m_to_y_requested:
        print(f"[build] INFO: Explicit .conf stock =m -> =y promotions ({len(m_to_y_requested)}): {', '.join(m_to_y_requested)}")
        sf.write(f"\n> ℹ️ **Explicit `.conf` stock `=m` → `=y` promotions ({len(m_to_y_requested)}):** `{'`, `'.join(m_to_y_requested[:20])}`\n")
    if m_to_y_unexpected:
        print(f"[build] WARN: Transitive stock =m -> =y promotions ({len(m_to_y_unexpected)}): {', '.join(m_to_y_unexpected)}")
        sf.write(f"\n> ⚠️ **Transitive stock `=m` → `=y` promotions ({len(m_to_y_unexpected)}):** `{'`, `'.join(m_to_y_unexpected[:20])}`\n")
    if not m_to_y_requested and not m_to_y_unexpected:
        print("[build] OK: Zero stock =m -> =y promotions.")
PYEOF

# Hard kABI & Android safety guard: abort immediately if dangerous options turned on
for bad_flag in CONFIG_CFS_BANDWIDTH CONFIG_CGROUP_PIDS CONFIG_BRIDGE_NETFILTER CONFIG_NF_TABLES CONFIG_DEVTMPFS_MOUNT; do
  if grep -qE "^${bad_flag}=y$" "$OUT_DIR/.config"; then
    echo "[build] ERROR: $bad_flag=y detected! Aborting to prevent GKI kABI bootloop or Android /dev breakage." >&2
    exit 1
  fi
done

if [ "$MISSING_REQUIRED" -ne 0 ]; then
  echo "[build] ERROR: One or more required Droidspaces/KernelSU options failed to enable." >&2
  exit 1
fi

# 10. Compile kernel Image
JOBS="$(nproc)"
echo "[build] Compiling Image using $JOBS threads..."
make "${MAKE_ARGS[@]}" -j"$JOBS" Image vmlinux.symvers

CCACHE_SUMMARY="disabled"
if [ "$USE_CCACHE" = "1" ] && command -v ccache >/dev/null 2>&1; then
  ccache -s || true
  CCACHE_SUMMARY="$(ccache -s 2>/dev/null | awk '/Hits:|Cache size/ && !seen[$1]++ {gsub(/["$]/, ""); printf "%s ", $0}' | sed 's/  */ /g; s/^ //; s/ $//' || echo 'enabled')"
fi

KERNEL_RELEASE="$(make -s "${MAKE_ARGS[@]}" kernelrelease 2>/dev/null | tail -n 1 | tr -d '[:space:]')"
IMAGE_PATH="$OUT_DIR/arch/arm64/boot/Image"

if [ ! -f "$IMAGE_PATH" ]; then
  echo "[build] ERROR: Kernel Image not found at $IMAGE_PATH" >&2
  exit 1
fi

BUILD_END_TS="$(date +%s)"
BUILD_ELAPSED_MIN="$(( (BUILD_END_TS - BUILD_START_TS) / 60 ))m $(( (BUILD_END_TS - BUILD_START_TS) % 60 ))s"

echo "[build] Success in ${BUILD_ELAPSED_MIN}! Kernel release: $KERNEL_RELEASE"
echo "[build] Image: $IMAGE_PATH ($(du -h "$IMAGE_PATH" | awk '{print $1}'))"

mkdir -p "$WORK_DIR"
cat > "$WORK_DIR/build_meta.env" <<EOF
KERNEL_RELEASE="${KERNEL_RELEASE}"
IMAGE_PATH="${IMAGE_PATH}"
LINEAGE_BRANCH="${LINEAGE_BRANCH}"
KERNEL_COMMIT="${KERNEL_COMMIT}"
MODULES_COMMIT="${MODULES_COMMIT}"
KSU_REF="${KSU_REF}"
KSU_COMMIT="${KSU_COMMIT}"
KABI_PATCH="${KABI_PATCH}"
CLANG_VERSION="${CLANG_VERSION}"
ENABLE_NTSYNC="${ENABLE_NTSYNC}"
LTO_MODE="${LTO_MODE}"
ENABLE_O3="${ENABLE_O3}"
SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH}"
BUILD_ELAPSED="${BUILD_ELAPSED_MIN}"
CCACHE_SUMMARY="${CCACHE_SUMMARY}"
EOF
