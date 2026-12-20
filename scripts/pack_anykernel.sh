#!/usr/bin/env bash
# ==============================================================================
# Packages the compiled GKI 6.1 Image into a reproducible AnyKernel3 zip,
# generates build-info.json, bundles helper scripts & config.diff, and writes SHA256SUMS.
# ==============================================================================
set -euo pipefail

export LC_ALL=C
export TZ=UTC

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
WORK_DIR="${WORK_DIR:-$REPO_ROOT/work}"
DIST_DIR="${DIST_DIR:-$REPO_ROOT/dist}"

if [ -f "$WORK_DIR/build_meta.env" ]; then
  set -a
  # shellcheck disable=SC1091
  source "$WORK_DIR/build_meta.env"
  set +a
fi

IMAGE_PATH="${IMAGE_PATH:?IMAGE_PATH is not set. Run scripts/build.sh first.}"
KERNEL_RELEASE="${KERNEL_RELEASE:-6.1-sm8650}"
LINEAGE_BRANCH="${LINEAGE_BRANCH:-lineage-24.0}"
EPOCH="${SOURCE_DATE_EPOCH:-$(date -u +%s)}"

if [ ! -f "$IMAGE_PATH" ]; then
  echo "[pack] ERROR: Image not found at $IMAGE_PATH" >&2
  exit 1
fi

AK3_DIR="$WORK_DIR/AnyKernel3"
rm -rf "$AK3_DIR"

echo "[pack] Cloning WildKernels/AnyKernel3 (branch: gki-2.0)..."
git clone --depth=1 --branch gki-2.0 https://github.com/WildKernels/AnyKernel3.git "$AK3_DIR"

# Apply caihong anykernel.sh and copy compiled Image
cp "$REPO_ROOT/anykernel3/anykernel.sh" "$AK3_DIR/anykernel.sh"
chmod +x "$AK3_DIR/anykernel.sh"
cp "$IMAGE_PATH" "$AK3_DIR/Image"

# Clean git metadata before zipping
rm -rf "$AK3_DIR/.git" "$AK3_DIR/.github" "$AK3_DIR/README.md"

rm -rf "$DIST_DIR"
mkdir -p "$DIST_DIR"
DATE_TAG="$(date -u +%Y%m%d)"
SAFE_VER="$(echo "$KERNEL_RELEASE" | cut -d'-' -f1)"
ZIP_NAME="AnyKernel3-caihong-${LINEAGE_BRANCH}-${SAFE_VER}-KernelSU-Droidspaces-${DATE_TAG}.zip"
ZIP_PATH="$DIST_DIR/$ZIP_NAME"

# Normalize timestamps & file order for reproducible AnyKernel3 zip (-X strips extra UID/GID attrs)
echo "[pack] Creating reproducible $ZIP_PATH (SOURCE_DATE_EPOCH=$EPOCH)..."
find "$AK3_DIR" -exec touch -h -d "@${EPOCH}" {} +
pushd "$AK3_DIR" >/dev/null
find . -type f ! -path '*/.git*' ! -name 'README.md' ! -name '*placeholder' \
  | sed 's|^\./||' | LC_ALL=C sort | zip -9 -X -@ "$ZIP_PATH"
popd >/dev/null

# Copy post-flash verification, KernelSU boot tuning helpers & config.diff into dist/
cp "$REPO_ROOT/scripts/check_device.sh" "$DIST_DIR/check_device.sh"
cp "$REPO_ROOT/scripts/99-caihong-tune.sh" "$DIST_DIR/99-caihong-tune.sh"
chmod +x "$DIST_DIR/check_device.sh" "$DIST_DIR/99-caihong-tune.sh"

DIFF_FILES=()
if [ -f "$WORK_DIR/config.diff" ]; then
  cp "$WORK_DIR/config.diff" "$DIST_DIR/config.diff"
  DIFF_FILES+=("config.diff")
fi

export ZIP_NAME ZIP_SHA256 IMAGE_SHA256 DIFF_SHA256 BUILT_AT_UTC RUN_URL EPOCH LINEAGE_BRANCH KERNEL_RELEASE
ZIP_SHA256="$(sha256sum "$ZIP_PATH" | awk '{print $1}')"
IMAGE_SHA256="$(sha256sum "$IMAGE_PATH" | awk '{print $1}')"
DIFF_SHA256=""
if [ -f "$DIST_DIR/config.diff" ]; then
  DIFF_SHA256="$(sha256sum "$DIST_DIR/config.diff" | awk '{print $1}')"
fi
BUILT_AT_UTC="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
RUN_URL=""
if [ -n "${GITHUB_SERVER_URL:-}" ] && [ -n "${GITHUB_REPOSITORY:-}" ] && [ -n "${GITHUB_RUN_ID:-}" ]; then
  RUN_URL="${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID}"
fi

# Generate structured build-info.json safely via quoted heredoc + os.environ
python3 - "$DIST_DIR/build-info.json" <<'PYEOF'
import json
import os
import sys

env = os.environ.get
info = {
    "device": "OnePlus Pad 2",
    "codename": "caihong",
    "soc": "sm8650",
    "lineage_branch": env("LINEAGE_BRANCH", "lineage-24.0"),
    "kernel_release": env("KERNEL_RELEASE", "unknown"),
    "kernel_banner": env("KERNEL_BANNER", ""),
    "commits": {
        "kernel": env("KERNEL_COMMIT", "unknown"),
        "modules": env("MODULES_COMMIT", "unknown"),
        "kernelsu": env("KSU_COMMIT", "unknown"),
    },
    "build": {
        "clang_version": env("CLANG_VERSION", "unknown"),
        "lto_mode": env("LTO_MODE", "thin"),
        "enable_o3": env("ENABLE_O3", "false"),
        "enable_ntsync": env("ENABLE_NTSYNC", "true"),
        "kabi_patch": env("KABI_PATCH", "unknown"),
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
        "vermagic_clean": env("KMI_VERMAGIC_CLEAN", "true") == "true",
        "btf_present": env("KMI_BTF_PRESENT", "false") == "true",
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
sha256sum "$ZIP_NAME" > "${ZIP_NAME}.sha256"
sha256sum "$ZIP_NAME" "build-info.json" "check_device.sh" "99-caihong-tune.sh" "${DIFF_FILES[@]}" > "SHA256SUMS"
popd >/dev/null

echo "[pack] Done!"
ls -lh "$DIST_DIR"
cat "$DIST_DIR/SHA256SUMS"

cat >> "$WORK_DIR/build_meta.env" <<EOF
ZIP_NAME="${ZIP_NAME}"
ZIP_PATH="${ZIP_PATH}"
ZIP_SHA256="${ZIP_SHA256}"
IMAGE_SHA256="${IMAGE_SHA256}"
EOF
