#!/usr/bin/env bash
# ==============================================================================
# Packages the compiled GKI 6.1 Image into a reproducible AnyKernel3 zip,
# generates build-info.json, bundles helper scripts & config.diff, and writes SHA256SUMS.
# ==============================================================================
set -euo pipefail

export LC_ALL=C
export TZ=UTC

LOG_TAG="pack"
# shellcheck source=scripts/lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
load_device_conf

WORK_DIR="$(abs_dir "${WORK_DIR:-$REPO_ROOT/work}")"
DIST_DIR="${DIST_DIR:-$REPO_ROOT/dist}"
META_FILE="$WORK_DIR/build_meta.env"

if [ -f "$META_FILE" ]; then
  set -a
  # shellcheck disable=SC1090
  source "$META_FILE"
  set +a
fi

IMAGE_PATH="${IMAGE_PATH:?IMAGE_PATH is not set. Run scripts/build.sh first.}"
KERNEL_RELEASE="${KERNEL_RELEASE:-6.1-${SOC_NAME}}"
EPOCH="${SOURCE_DATE_EPOCH:-$(date -u +%s)}"

[ -f "$IMAGE_PATH" ] || die "Image not found at $IMAGE_PATH"

AK3_DIR="$WORK_DIR/AnyKernel3"
rm -rf "$AK3_DIR"

log "Cloning $ANYKERNEL_REPO (branch: $ANYKERNEL_BRANCH)..."
git clone --depth=1 --branch "$ANYKERNEL_BRANCH" "$ANYKERNEL_REPO" "$AK3_DIR"

cp "$REPO_ROOT/anykernel3/anykernel.sh" "$AK3_DIR/anykernel.sh"
chmod +x "$AK3_DIR/anykernel.sh"
cp "$IMAGE_PATH" "$AK3_DIR/Image"
rm -rf "$AK3_DIR/.git" "$AK3_DIR/.github" "$AK3_DIR/README.md"

rm -rf "$DIST_DIR"
DIST_DIR="$(abs_dir "$DIST_DIR")"

DATE_TAG="$(date -u -d "@${EPOCH}" +%Y%m%d 2>/dev/null || date -u +%Y%m%d)"
SAFE_BRANCH="${LINEAGE_BRANCH//\//-}"
SAFE_VER="$(echo "$KERNEL_RELEASE" | cut -d'-' -f1 | tr -dc '0-9.')"
ZIP_NAME="AnyKernel3-${DEVICE_CODENAME}-${SAFE_BRANCH}-${SAFE_VER}-KernelSU-Droidspaces-${DATE_TAG}.zip"
ZIP_PATH="$DIST_DIR/$ZIP_NAME"

# Normalize timestamps & file order for reproducible AnyKernel3 zip (-X strips UID/GID attrs)
log "Creating reproducible $ZIP_PATH (SOURCE_DATE_EPOCH=$EPOCH)..."
find "$AK3_DIR" -exec touch -h -d "@${EPOCH}" {} +
pushd "$AK3_DIR" >/dev/null
find . -type f ! -path '*/.git*' ! -name 'README.md' ! -name '*placeholder' \
  | sed 's|^\./||' | LC_ALL=C sort | zip -9 -X -@ "$ZIP_PATH"
popd >/dev/null

# Bundle post-flash helpers & config.diff into dist/
cp "$REPO_ROOT/scripts/check_device.sh" "$DIST_DIR/check_device.sh"
chmod +x "$DIST_DIR/check_device.sh"

HELPER_FILES=("check_device.sh")
TUNE_NAME=""
TUNE_SRC="$REPO_ROOT/${TUNE_SCRIPT:-scripts/99-${DEVICE_CODENAME}-tune.sh}"
if [ -f "$TUNE_SRC" ]; then
  TUNE_NAME="$(basename "$TUNE_SRC")"
  cp "$TUNE_SRC" "$DIST_DIR/$TUNE_NAME"
  chmod +x "$DIST_DIR/$TUNE_NAME"
  HELPER_FILES+=("$TUNE_NAME")
fi

DIFF_FILES=()
DIFF_SHA256=""
if [ -f "$WORK_DIR/config.diff" ]; then
  cp "$WORK_DIR/config.diff" "$DIST_DIR/config.diff"
  DIFF_FILES+=("config.diff")
  DIFF_SHA256="$(sha256sum "$DIST_DIR/config.diff" | awk '{print $1}')"
fi

ZIP_SHA256="$(sha256sum "$ZIP_PATH" | awk '{print $1}')"
IMAGE_SHA256="$(sha256sum "$IMAGE_PATH" | awk '{print $1}')"
BUILT_AT_UTC="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

RUN_URL=""
if [ -n "${GITHUB_SERVER_URL:-}" ] && [ -n "${GITHUB_REPOSITORY:-}" ] && [ -n "${GITHUB_RUN_ID:-}" ]; then
  RUN_URL="${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID}"
fi

export DEVICE_NAME DEVICE_CODENAME SOC_NAME LINEAGE_BRANCH KERNEL_RELEASE
export ZIP_NAME ZIP_SHA256 IMAGE_SHA256 DIFF_SHA256 BUILT_AT_UTC RUN_URL EPOCH WORK_DIR

python3 - "$DIST_DIR/build-info.json" <<'PYEOF'
import json
import os
import sys

env = os.environ.get

def as_bool(val, default=False):
    if val is None:
        return default
    return str(val).strip().lower() in ("1", "true", "yes", "on")

patch_sha256 = {}
sha_log = os.path.join(env("WORK_DIR", ""), "patch_sha256.tsv")
if os.path.isfile(sha_log):
    with open(sha_log, "r", encoding="utf-8", errors="replace") as pf:
        for line in pf:
            parts = line.strip().split("\t", 1)
            if len(parts) == 2 and parts[0]:
                patch_sha256[parts[0]] = parts[1]

info = {
    "device": env("DEVICE_NAME", "OnePlus Pad 2"),
    "codename": env("DEVICE_CODENAME", "caihong"),
    "soc": env("SOC_NAME", "sm8650"),
    "lineage_branch": env("LINEAGE_BRANCH", "lineage-24.0"),
    "kernel_release": env("KERNEL_RELEASE", "unknown"),
    "kernel_banner": env("KERNEL_BANNER", ""),
    "commits": {
        "kernel": env("KERNEL_COMMIT", "unknown"),
        "modules": env("MODULES_COMMIT", "none"),
        "kernelsu": env("KSU_COMMIT", "unknown"),
    },
    "build": {
        "clang_version": env("CLANG_VERSION", "unknown"),
        "lto_mode": env("LTO_MODE", "thin"),
        "enable_o3": as_bool(env("ENABLE_O3"), False),
        "enable_ntsync": as_bool(env("ENABLE_NTSYNC"), True),
        "kabi_patch": env("KABI_PATCH", "unknown"),
        "patch_sha256": patch_sha256,
        "source_date_epoch": int(env("EPOCH") or 0),
        "elapsed": env("BUILD_ELAPSED", "n/a"),
        "built_at_utc": env("BUILT_AT_UTC", ""),
        "workflow_run_url": env("RUN_URL", ""),
    },
    "kmi_check": {
        "status": env("KMI_CHECK_STATUS", "not_run"),
        "exported_symbols": int(env("KMI_EXPORTED_SYMBOLS") or 0),
        "stg_checked": int(env("KMI_STG_CHECKED") or 0),
        "crc_mismatches": int(env("KMI_CRC_MISMATCHES") or 0),
        "vermagic_clean": as_bool(env("KMI_VERMAGIC_CLEAN"), True),
        "btf_present": as_bool(env("KMI_BTF_PRESENT"), False),
    },
    "artifacts": {
        "zip_name": env("ZIP_NAME", ""),
        "zip_sha256": env("ZIP_SHA256", ""),
        "image_sha256": env("IMAGE_SHA256", ""),
        "config_diff_sha256": env("DIFF_SHA256", ""),
    },
}

with open(sys.argv[1], "w", encoding="utf-8") as f:
    json.dump(info, f, indent=2)
    f.write("\n")
PYEOF

pushd "$DIST_DIR" >/dev/null
sha256sum "$ZIP_NAME" "build-info.json" "${HELPER_FILES[@]}" ${DIFF_FILES[@]+"${DIFF_FILES[@]}"} > "SHA256SUMS"
popd >/dev/null

log "Done!"
ls -lh "$DIST_DIR"
cat "$DIST_DIR/SHA256SUMS"

meta_set "$META_FILE" ZIP_NAME "$ZIP_NAME"
meta_set "$META_FILE" ZIP_PATH "$ZIP_PATH"
meta_set "$META_FILE" ZIP_SHA256 "$ZIP_SHA256"
meta_set "$META_FILE" IMAGE_SHA256 "$IMAGE_SHA256"
meta_set "$META_FILE" TUNE_NAME "$TUNE_NAME"
