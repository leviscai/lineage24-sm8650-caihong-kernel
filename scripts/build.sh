#!/usr/bin/env bash
# ==============================================================================
# Reproducible GKI 6.1 Kernel Builder (configured via device.conf)
#   - Parallel shallow clone of kernel & sibling modules repo (needed for Kconfig symlinks)
#   - Safe incremental local re-runs with optional commit pinning
#   - Deterministic SOURCE_DATE_EPOCH / KBUILD_BUILD_* metadata + ccache + ThinLTO
#   - Automatic config.base diffconfig & single-source-of-truth kABI config audit
#   - Official KernelSU + Droidspaces + Extras + optional root-only NTSync
# ==============================================================================
set -euo pipefail

BUILD_START_TS="$(date +%s)"
LOG_TAG="build"

# shellcheck source=scripts/lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
load_device_conf

# Build knobs (environment overrides take precedence over device.conf defaults)
KERNEL_REF="${KERNEL_REF:-}"
ENABLE_NTSYNC="${ENABLE_NTSYNC:-1}"
LTO_MODE="${LTO_MODE:-thin}"          # thin | full | none
ENABLE_O3="${ENABLE_O3:-0}"           # 1/true = -O3, 0/false = stock -O2
USE_CCACHE="${USE_CCACHE:-1}"

case "$LTO_MODE" in
  thin|full|none) ;;
  *) die "Invalid LTO_MODE='$LTO_MODE' (expected: thin, full, or none)." ;;
esac

WORK_DIR="$(abs_dir "${WORK_DIR:-$REPO_ROOT/work}")"
TOOLCHAIN_DIR="${TOOLCHAIN_DIR:-$WORK_DIR/toolchain}"
THINLTO_CACHE_DIR="${THINLTO_CACHE_DIR:-$REPO_ROOT/.thinlto-cache}"
KERNEL_DIR="$WORK_DIR/$SOC_NAME"
MODULES_DIR="$WORK_DIR/${SOC_NAME}-modules"
OUT_DIR="$KERNEL_DIR/out"

# 1. Toolchain setup
"$REPO_ROOT/scripts/setup_toolchain.sh" "$TOOLCHAIN_DIR"
export PATH="$TOOLCHAIN_DIR/bin:$PATH"
CLANG_VERSION="$(clang --version | head -n 1)"

# 2. Fetch or reset kernel & sibling modules repos in parallel
# Note: LineageOS SM8650 kernel contains relative Kconfig symlinks pointing into
#       ../sm8650-modules (e.g. drivers/base/kernelFwUpdate/Kconfig), so the
#       sibling modules checkout is required even for boot-only GKI builds.
prepare_repo() {
  local repo="$1"
  local dest="$2"
  local branch="$3"
  local ref="$4"

  if [ -d "$dest/.git" ]; then
    log "Reusing existing checkout at $dest (resetting edits, keeping out/)..."
    git -C "$dest" reset --hard -q
    git -C "$dest" clean -fd -q -e out
    if [ -n "$ref" ]; then
      git -C "$dest" fetch --depth=1 origin "$ref"
      git -C "$dest" checkout -q FETCH_HEAD
    fi
    return
  fi

  rm -rf "$dest"
  if [ -n "$ref" ]; then
    log "Fetching $repo (pinned ref: $ref)..."
    mkdir -p "$dest"
    git -C "$dest" init -q
    git -C "$dest" remote add origin "$repo"
    git -C "$dest" fetch --depth=1 origin "$ref"
    git -C "$dest" checkout -q FETCH_HEAD
  else
    log "Cloning $repo (branch: $branch)..."
    git clone --depth=1 --single-branch --branch "$branch" "$repo" "$dest"
  fi
}

if [ -n "${MODULES_REPO:-}" ]; then
  prepare_repo "$KERNEL_REPO" "$KERNEL_DIR" "$LINEAGE_BRANCH" "$KERNEL_REF" &
  PID_KERNEL=$!
  prepare_repo "$MODULES_REPO" "$MODULES_DIR" "$LINEAGE_BRANCH" "" &
  PID_MODULES=$!
  RC_KERNEL=0; RC_MODULES=0
  wait "$PID_KERNEL" || RC_KERNEL=$?
  wait "$PID_MODULES" || RC_MODULES=$?
  [ "$RC_KERNEL" -eq 0 ] || die "Failed to fetch kernel repo: $KERNEL_REPO"
  [ "$RC_MODULES" -eq 0 ] || die "Failed to fetch sibling modules repo: $MODULES_REPO"
  MODULES_COMMIT="$(git -C "$MODULES_DIR" rev-parse HEAD)"
else
  prepare_repo "$KERNEL_REPO" "$KERNEL_DIR" "$LINEAGE_BRANCH" "$KERNEL_REF"
  MODULES_COMMIT="none"
fi

KERNEL_COMMIT="$(git -C "$KERNEL_DIR" rev-parse HEAD)"
log "Kernel commit:  $KERNEL_COMMIT"
log "Modules commit: $MODULES_COMMIT (sibling tree for Kconfig symlinks; prebuilt vendor_dlkm untouched)"

# Deterministic build environment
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

# Assemble defconfig target list from device.conf
DEFCONFIG="$KERNEL_DIR/arch/arm64/configs/$DEFCONFIG_BASE"
[ -f "$DEFCONFIG" ] || die "Base defconfig not found: $DEFCONFIG"

DEFCONFIG_TARGETS=("$DEFCONFIG_BASE")
for frag in ${DEFCONFIG_FRAGMENTS[@]+"${DEFCONFIG_FRAGMENTS[@]}"}; do
  if [ -f "$KERNEL_DIR/arch/arm64/configs/$frag" ]; then
    DEFCONFIG_TARGETS+=("$frag")
  fi
done

# 3. Strip -dirty suffix (keep CONFIG_LOCALVERSION_AUTO=y so UTS_RELEASE matches
#    stock LineageOS vermagic like 6.1.182-g<12-char-sha>, never 6.1.182+)
if [ -f "$KERNEL_DIR/scripts/setlocalversion" ]; then
  sed -i 's/-dirty//g' "$KERNEL_DIR/scripts/setlocalversion"
fi

log "Capturing stock baseline config.base from: ${DEFCONFIG_TARGETS[*]}"
make "${MAKE_ARGS[@]}" "${DEFCONFIG_TARGETS[@]}"
cp "$OUT_DIR/.config" "$WORK_DIR/config.base"

# 4. Apply Droidspaces kABI patch + ABI-safe GKI options
KABI_PATCH="$KABI_PATCH" "$REPO_ROOT/scripts/apply_droidspaces.sh" "$KERNEL_DIR" "$REPO_ROOT/config/droidspaces.conf"

# 5. Apply audited kABI-safe extras + optional NTSync (root-only)
ENABLE_NTSYNC="$ENABLE_NTSYNC" "$REPO_ROOT/scripts/apply_extras.sh" "$KERNEL_DIR" "$REPO_ROOT/config/extras.conf"

# 6. Integrate official KernelSU
KSU_REF="$KSU_REF" "$REPO_ROOT/scripts/setup_ksu.sh" "$KERNEL_DIR"
KSU_COMMIT="$(git -C "$KERNEL_DIR/KernelSU" rev-parse HEAD 2>/dev/null || echo "$KSU_REF")"

# 7. Configure LTO mode
log "Configuring LTO=$LTO_MODE..."
case "$LTO_MODE" in
  none)
    set_defconfig_opt "$DEFCONFIG" "CONFIG_LTO_CLANG_THIN" "n"
    set_defconfig_opt "$DEFCONFIG" "CONFIG_LTO_CLANG_FULL" "n"
    set_defconfig_opt "$DEFCONFIG" "CONFIG_LTO_NONE" "y"
    ;;
  full)
    set_defconfig_opt "$DEFCONFIG" "CONFIG_LTO_CLANG_THIN" "n"
    set_defconfig_opt "$DEFCONFIG" "CONFIG_LTO_NONE" "n"
    set_defconfig_opt "$DEFCONFIG" "CONFIG_LTO_CLANG_FULL" "y"
    ;;
  thin)
    set_defconfig_opt "$DEFCONFIG" "CONFIG_LTO_CLANG_FULL" "n"
    set_defconfig_opt "$DEFCONFIG" "CONFIG_LTO_NONE" "n"
    set_defconfig_opt "$DEFCONFIG" "CONFIG_LTO_CLANG_THIN" "y"
    ;;
esac

# 8. Compiler flags, ccache & ThinLTO cache wrapper
if is_true "$ENABLE_O3"; then
  log "Compiler optimization: -O3 (via KCFLAGS)"
  export KCFLAGS="-O3"
else
  log "Compiler optimization: stock -O2"
fi

if is_true "$USE_CCACHE" && command -v ccache >/dev/null 2>&1; then
  export CCACHE_BASEDIR="$WORK_DIR"
  export CCACHE_NOHASHDIR=1
  export CCACHE_COMPILERCHECK=content
  export CCACHE_COMPRESS=1
  export CCACHE_SLOPPINESS="pch_defines,time_macros,file_macro,include_file_mtime,include_file_ctime"
  MAKE_ARGS+=(CC="ccache clang")
  ccache -z || true
fi

if [ "$LTO_MODE" = "thin" ]; then
  THINLTO_CACHE_DIR="$(abs_dir "$THINLTO_CACHE_DIR")"
  LD_WRAPPER="$WORK_DIR/ld-thinlto-wrapper.sh"
  cat > "$LD_WRAPPER" <<EOF
#!/usr/bin/env bash
for arg in "\$@"; do
  case "\$arg" in
    --version|-v|-V) exec "${TOOLCHAIN_DIR}/bin/ld.lld" "\$@" ;;
  esac
done
exec "${TOOLCHAIN_DIR}/bin/ld.lld" "\$@" \\
  --thinlto-cache-dir="${THINLTO_CACHE_DIR}" \\
  --thinlto-cache-policy="cache_size_bytes=1g:prune_after=168h" \\
  --thinlto-jobs="\$(nproc)"
EOF
  chmod +x "$LD_WRAPPER"
  MAKE_ARGS+=(LD="$LD_WRAPPER")
fi

log "Generating final .config from: ${DEFCONFIG_TARGETS[*]}"
make "${MAKE_ARGS[@]}" "${DEFCONFIG_TARGETS[@]}"

if [ -f "$KERNEL_DIR/scripts/diffconfig" ]; then
  python3 "$KERNEL_DIR/scripts/diffconfig" "$WORK_DIR/config.base" "$OUT_DIR/.config" > "$WORK_DIR/config.diff" || true
  log "Saved diffconfig ($(wc -l < "$WORK_DIR/config.diff") lines) to $WORK_DIR/config.diff"
fi

# 9. Fail-fast pahole, config & kABI audit BEFORE compilation
log "Running fail-fast pahole, config & kABI audit..."

if grep -qE "^CONFIG_DEBUG_INFO_BTF=y$" "$OUT_DIR/.config"; then
  command -v pahole >/dev/null 2>&1 || die "CONFIG_DEBUG_INFO_BTF=y requires 'pahole' (install package: dwarves)."
  log "pahole available: $(pahole --version 2>/dev/null || echo 'installed')"
fi

NTSYNC_FLAG="0"
is_true "$ENABLE_NTSYNC" && NTSYNC_FLAG="1"

python3 - "$WORK_DIR/config.base" "$OUT_DIR/.config" \
  "$REPO_ROOT/config/droidspaces.conf" "$REPO_ROOT/config/extras.conf" \
  "$WORK_DIR/config_summary.md" "$NTSYNC_FLAG" ${FORBIDDEN_FLAGS[@]+"${FORBIDDEN_FLAGS[@]}"} <<'PYEOF'
import re
import sys

base_path, final_path, ds_path, ex_path, summary_path, ntsync_flag = sys.argv[1:7]
forbidden = sys.argv[7:]

def parse_cfg(path):
    res = {}
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        for line in f:
            s = line.strip()
            m = re.match(r"^(CONFIG_[A-Za-z0-9_]+)=(.+)$", s)
            if m:
                res[m.group(1)] = m.group(2)
            else:
                m_off = re.match(r"^#\s*(CONFIG_[A-Za-z0-9_]+)\s+is not set$", s)
                if m_off:
                    res[m_off.group(1)] = "n"
    return res

base_cfg = parse_cfg(base_path)
final_cfg = parse_cfg(final_path)
ds_req = parse_cfg(ds_path)
ex_req = parse_cfg(ex_path)

required = dict(ds_req)
required["CONFIG_KSU"] = "y"
if ntsync_flag == "1":
    required["CONFIG_NTSYNC"] = "y"

errors = []
rows = []

for key, want in required.items():
    got = final_cfg.get(key, "n")
    if got == want:
        rows.append((key, f"✅ `{want}`"))
    elif want == "y" and got == "m":
        errors.append(f"Required option resolved to =m (boot-only Image): {key}")
        rows.append((key, "❌ resolved to `=m`"))
    else:
        errors.append(f"Required option mismatch: {key} (want={want}, got={got})")
        rows.append((key, f"❌ `{got}` (want `{want}`)"))

ex_mod = []
ex_missing = []
for key, want in ex_req.items():
    got = final_cfg.get(key, "n")
    if got == want:
        rows.append((key, f"✅ `{want}`"))
    elif want == "y" and got == "m":
        ex_mod.append(key)
        rows.append((key, "⚠️ resolved to `=m`"))
    else:
        ex_missing.append(key)
        rows.append((key, f"⚠️ `{got}` (want `{want}`)"))

for bad in forbidden:
    if final_cfg.get(bad) in ("y", "m"):
        errors.append(f"Forbidden kABI/Android option enabled: {bad}={final_cfg[bad]}")
        rows.append((bad, f"❌ FORBIDDEN (`{final_cfg[bad]}`)"))

requested_y = {k for k, v in {**required, **ex_req}.items() if v == "y"}
m_to_y_all = sorted(k for k, v in base_cfg.items() if v == "m" and final_cfg.get(k) == "y")
m_to_y_req = [k for k in m_to_y_all if k in requested_y]
m_to_y_trans = [k for k in m_to_y_all if k not in requested_y]

with open(summary_path, "w", encoding="utf-8") as sf:
    sf.write("| Option | Status |\n")
    sf.write("| --- | --- |\n")
    for k, st in rows:
        sf.write(f"| `{k}` | {st} |\n")
    if ex_mod:
        sf.write(f"\n> ⚠️ **Extras resolved to `=m`:** `{'`, `'.join(ex_mod)}`\n")
    if ex_missing:
        sf.write(f"\n> ⚠️ **Extras not matching target value:** `{'`, `'.join(ex_missing)}`\n")
    if m_to_y_req:
        sf.write(f"\n> ℹ️ **Explicit `.conf` stock `=m` → `=y` ({len(m_to_y_req)}):** `{'`, `'.join(m_to_y_req[:20])}`\n")
    if m_to_y_trans:
        sf.write(f"\n> ⚠️ **Transitive stock `=m` → `=y` ({len(m_to_y_trans)}):** `{'`, `'.join(m_to_y_trans[:20])}`\n")

if ex_mod:
    print(f"[build] WARN: Extras resolved to =m (unused in boot-only Image): {', '.join(ex_mod)}")
if ex_missing:
    print(f"[build] WARN: Extras not enabled after defconfig: {', '.join(ex_missing)}")
if m_to_y_req:
    print(f"[build] INFO: Explicit .conf stock =m -> =y ({len(m_to_y_req)}): {', '.join(m_to_y_req)}")
if m_to_y_trans:
    print(f"[build] WARN: Transitive stock =m -> =y ({len(m_to_y_trans)}): {', '.join(m_to_y_trans)}")
if not m_to_y_req and not m_to_y_trans:
    print("[build] OK: Zero stock =m -> =y promotions.")

if errors:
    for e in errors:
        print(f"[build] ERROR: {e}", file=sys.stderr)
    sys.exit(1)

print(f"[build] OK: {len(required)} required + {len(ex_req)} extra options audited, {len(forbidden)} kABI guards clear.")
PYEOF

# 9b. Fast pre-build kABI CRC canary (~15s) + automatic binary-search bisector:
#     Compiles only net/core/skbuff.o and checks __crc___alloc_skb against
#     android/abi_gki_aarch64.stg. On mismatch, bisects config.diff in ~20s
#     to pinpoint the exact CONFIG_* flag(s) that broke kABI CRC.
JOBS="$(nproc)"
STG_FILE="$KERNEL_DIR/android/abi_gki_aarch64.stg"

read_skb_crc() {
  local symver="$OUT_DIR/net/core/.skbuff.o.symversions"
  local obj="$OUT_DIR/net/core/skbuff.o"
  local crc=""
  if [ -f "$symver" ]; then
    crc="$(awk '/__crc___alloc_skb/ { for (i=1;i<=NF;i++) if ($i ~ /^0x[0-9a-fA-F]+;?$/){ gsub(/;/,"",$i); print tolower($i); exit } }' "$symver")"
  fi
  if [ -z "$crc" ] && [ -f "$obj" ]; then
    crc="$(llvm-nm "$obj" 2>/dev/null | awk '$3 == "__crc___alloc_skb" {print "0x" tolower(substr($1, length($1)-7)); exit}')"
  fi
  echo "$crc"
}

if is_true "${STRICT_STG_CRC:-1}" && [ -f "$STG_FILE" ]; then
  EXPECTED_SKB_CRC="$(python3 - "$STG_FILE" <<'PYEOF'
import sys
in_sym, name, crc, defined = False, None, None, False
with open(sys.argv[1], encoding="utf-8", errors="replace") as f:
    for line in f:
        s = line.strip()
        if s.startswith("elf_symbol {"):
            in_sym, name, crc, defined = True, None, None, False
        elif in_sym:
            if s == "}":
                if defined and name == "__alloc_skb" and crc:
                    print(crc.lower())
                    sys.exit(0)
                in_sym = False
            elif s.startswith('name: "'):
                name = s[7:-1]
            elif s == "is_defined: true":
                defined = True
            elif s.startswith("crc: 0x"):
                crc = s.split("crc:")[1].strip()
PYEOF
)"
  if [ -n "$EXPECTED_SKB_CRC" ]; then
    log "Running 15s kABI CRC canary on net/core/skbuff.o (expect __alloc_skb=$EXPECTED_SKB_CRC)..."
    make "${MAKE_ARGS[@]}" -j"$JOBS" prepare modules_prepare net/core/skbuff.o
    GOT_SKB_CRC="$(read_skb_crc)"
    if [ -z "$GOT_SKB_CRC" ]; then
      warn "Could not extract __crc___alloc_skb from .skbuff.o.symversions or skbuff.o (files: $(ls -la "$OUT_DIR/net/core/"*skbuff* 2>/dev/null || true))"
    elif [ "$GOT_SKB_CRC" != "$EXPECTED_SKB_CRC" ]; then
      warn "kABI CRC canary FAILED! __alloc_skb=$GOT_SKB_CRC (expected $EXPECTED_SKB_CRC)."
      warn "Running ~20s binary search to pinpoint the exact culprit CONFIG_* option(s)..."
      cp "$OUT_DIR/.config" "$WORK_DIR/config.broken"

      test_cfg_crc() {
        rm -f "$OUT_DIR/net/core/skbuff.o" "$OUT_DIR/net/core/.skbuff.o.symversions"
        make "${MAKE_ARGS[@]}" -j"$JOBS" olddefconfig net/core/skbuff.o >/dev/null 2>&1 || true
        read_skb_crc
      }

      # 1) Verify stock config.base
      cp "$WORK_DIR/config.base" "$OUT_DIR/.config"
      BASE_CRC="$(test_cfg_crc)"
      log "Baseline stock config.base __alloc_skb CRC = ${BASE_CRC:-unknown} (expected $EXPECTED_SKB_CRC)"

      if [ "$BASE_CRC" = "$EXPECTED_SKB_CRC" ]; then
        # 2) Binary search enabled options from droidspaces.conf + extras.conf + KSU + NTSync
        python3 - "$WORK_DIR/config.base" "$WORK_DIR/config.broken" "$OUT_DIR/.config" "$EXPECTED_SKB_CRC" "$KERNEL_DIR" "$OUT_DIR" "$JOBS" <<'PYEOF'
import os, re, subprocess, sys

base_path, broken_path, out_cfg, exp_crc, kdir, odir, jobs = sys.argv[1:8]

def parse(p):
    d = {}
    with open(p, encoding="utf-8", errors="replace") as f:
        for l in f:
            s = l.strip()
            m = re.match(r"^(CONFIG_[A-Za-z0-9_]+)=(.+)$", s)
            if m:
                d[m.group(1)] = m.group(2)
            else:
                m2 = re.match(r"^#\s*(CONFIG_[A-Za-z0-9_]+)\s+is not set$", s)
                if m2:
                    d[m2.group(1)] = "n"
    return d

base = parse(base_path)
broken = parse(broken_path)
changes = sorted((k, broken[k]) for k in broken if broken[k] != base.get(k, "n") and broken[k] in ("y", "m"))
print(f"[bisect] Testing {len(changes)} changed options against baseline {exp_crc}...")

base_lines = open(base_path, encoding="utf-8", errors="replace").read().splitlines()

def run_subset(subset):
    sub_map = dict(subset)
    out = []
    seen = set()
    for l in base_lines:
        m = re.match(r"^(?:#\s*)?(CONFIG_[A-Za-z0-9_]+)(?:=.*|\s+is not set)$", l.strip())
        if m and m.group(1) in sub_map:
            k = m.group(1)
            out.append(f"{k}={sub_map[k]}")
            seen.add(k)
        else:
            out.append(l)
    for k, v in subset:
        if k not in seen:
            out.append(f"{k}={v}")
    with open(out_cfg, "w", encoding="utf-8") as f:
        f.write("
".join(out) + "
")
    for fn in (os.path.join(odir, "net/core/skbuff.o"), os.path.join(odir, "net/core/.skbuff.o.symversions")):
        if os.path.exists(fn):
            os.unlink(fn)
    cmd = [
        "make", "-C", kdir, f"O={odir}", "ARCH=arm64", "LLVM=1", "LLVM_IAS=1",
        "CROSS_COMPILE=aarch64-linux-gnu-", f"-j{jobs}", "olddefconfig", "net/core/skbuff.o"
    ]
    subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    symver = os.path.join(odir, "net/core/.skbuff.o.symversions")
    if os.path.isfile(symver):
        for line in open(symver, encoding="utf-8", errors="replace"):
            if "__crc___alloc_skb" in line:
                m = re.search(r"0x[0-9a-fA-F]+", line)
                if m:
                    return m.group(0).lower()
    nm = subprocess.run(["llvm-nm", os.path.join(odir, "net/core/skbuff.o")], capture_output=True, text=True)
    for line in nm.stdout.splitlines():
        parts = line.split()
        if len(parts) >= 3 and parts[2] == "__crc___alloc_skb":
            return "0x" + parts[0][-8:].lower()
    return ""

# Find all minimal culprit options via recursive binary search
culprits = []
def find_culprits(opts):
    if not opts:
        return
    if len(opts) == 1:
        culprits.append(opts[0])
        return
    mid = len(opts) // 2
    left, right = opts[:mid], opts[mid:]
    c_left = run_subset(left)
    if c_left and c_left != exp_crc:
        find_culprits(left)
    c_right = run_subset(right)
    if c_right and c_right != exp_crc:
        find_culprits(right)
    if (not c_left or c_left == exp_crc) and (not c_right or c_right == exp_crc):
        print(f"[bisect] Interaction between halves ({len(opts)} opts): {[k for k,_ in opts[:10]]}")

find_culprits(changes)
print(f"[bisect] CULPRIT OPTION(S) BREAKING __alloc_skb CRC: {culprits}")
PYEOF
      fi
      die "Aborting before full build due to kABI CRC break (__alloc_skb: got $GOT_SKB_CRC, expected $EXPECTED_SKB_CRC)."
    else
      log "OK: kABI CRC canary passed (__alloc_skb=$GOT_SKB_CRC matches STG)."
    fi
  fi
fi

# 10. Compile kernel Image (vmlinux automatically runs MODPOST and writes vmlinux.symvers)
log "Compiling Image using $JOBS threads..."
make "${MAKE_ARGS[@]}" -j"$JOBS" Image

CCACHE_SUMMARY="disabled"
if is_true "$USE_CCACHE" && command -v ccache >/dev/null 2>&1; then
  ccache -s || true
  CCACHE_SUMMARY="$(ccache -s 2>/dev/null | awk '/Hits:|Cache size/ && !seen[$1]++ {gsub(/["$]/, ""); printf "%s ", $0}' | sed 's/  */ /g; s/^ //; s/ $//' || echo 'enabled')"
fi

KERNEL_RELEASE="$(make -s "${MAKE_ARGS[@]}" kernelrelease 2>/dev/null | tail -n 1 | tr -d '[:space:]')"
IMAGE_PATH="$OUT_DIR/arch/arm64/boot/Image"
[ -f "$IMAGE_PATH" ] || die "Kernel Image not found at $IMAGE_PATH"

BUILD_END_TS="$(date +%s)"
BUILD_ELAPSED_MIN="$(( (BUILD_END_TS - BUILD_START_TS) / 60 ))m $(( (BUILD_END_TS - BUILD_START_TS) % 60 ))s"

log "Success in ${BUILD_ELAPSED_MIN}! Kernel release: $KERNEL_RELEASE"
log "Image: $IMAGE_PATH ($(du -h "$IMAGE_PATH" | awk '{print $1}'))"

META_FILE="$WORK_DIR/build_meta.env"
: > "$META_FILE"
meta_set "$META_FILE" DEVICE_NAME "$DEVICE_NAME"
meta_set "$META_FILE" DEVICE_CODENAME "$DEVICE_CODENAME"
meta_set "$META_FILE" SOC_NAME "$SOC_NAME"
meta_set "$META_FILE" KERNEL_RELEASE "$KERNEL_RELEASE"
meta_set "$META_FILE" IMAGE_PATH "$IMAGE_PATH"
meta_set "$META_FILE" LINEAGE_BRANCH "$LINEAGE_BRANCH"
meta_set "$META_FILE" KERNEL_COMMIT "$KERNEL_COMMIT"
meta_set "$META_FILE" MODULES_COMMIT "$MODULES_COMMIT"
meta_set "$META_FILE" KSU_REF "$KSU_REF"
meta_set "$META_FILE" KSU_COMMIT "$KSU_COMMIT"
meta_set "$META_FILE" KABI_PATCH "$KABI_PATCH"
meta_set "$META_FILE" CLANG_VERSION "$CLANG_VERSION"
meta_set "$META_FILE" ENABLE_NTSYNC "$ENABLE_NTSYNC"
meta_set "$META_FILE" LTO_MODE "$LTO_MODE"
meta_set "$META_FILE" ENABLE_O3 "$ENABLE_O3"
meta_set "$META_FILE" SOURCE_DATE_EPOCH "$SOURCE_DATE_EPOCH"
meta_set "$META_FILE" BUILD_ELAPSED "$BUILD_ELAPSED_MIN"
meta_set "$META_FILE" CCACHE_SUMMARY "$CCACHE_SUMMARY"
