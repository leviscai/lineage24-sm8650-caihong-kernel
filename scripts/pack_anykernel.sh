#!/usr/bin/env bash
# ==============================================================================
# Packages the compiled GKI 6.1 Image into a flashable AnyKernel3 zip.
# Uses WildKernels/AnyKernel3 (gki-2.0) base + our minimal caihong anykernel.sh.
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
WORK_DIR="${WORK_DIR:-$REPO_ROOT/work}"
DIST_DIR="${DIST_DIR:-$REPO_ROOT/dist}"

if [ -f "$WORK_DIR/build_meta.env" ]; then
  # shellcheck disable=SC1091
  source "$WORK_DIR/build_meta.env"
fi

IMAGE_PATH="${IMAGE_PATH:?IMAGE_PATH is not set. Run scripts/build.sh first.}"
KERNEL_RELEASE="${KERNEL_RELEASE:-6.1-sm8650}"
LINEAGE_BRANCH="${LINEAGE_BRANCH:-lineage-24.0}"

if [ ! -f "$IMAGE_PATH" ]; then
  echo "[pack] ERROR: Image not found at $IMAGE_PATH" >&2
  exit 1
fi

AK3_DIR="$WORK_DIR/AnyKernel3"
rm -rf "$AK3_DIR"

echo "[pack] Cloning WildKernels/AnyKernel3 (branch: gki-2.0)..."
git clone --depth=1 --branch gki-2.0 https://github.com/WildKernels/AnyKernel3.git "$AK3_DIR"

# Apply our clean caihong anykernel.sh and copy compiled Image
cp "$REPO_ROOT/anykernel3/anykernel.sh" "$AK3_DIR/anykernel.sh"
chmod +x "$AK3_DIR/anykernel.sh"
cp "$IMAGE_PATH" "$AK3_DIR/Image"

# Clean git metadata before zipping
rm -rf "$AK3_DIR/.git" "$AK3_DIR/.github" "$AK3_DIR/README.md"

mkdir -p "$DIST_DIR"
DATE_TAG="$(date -u +%Y%m%d)"
SAFE_VER="$(echo "$KERNEL_RELEASE" | cut -d'-' -f1)"
ZIP_NAME="AnyKernel3-caihong-${LINEAGE_BRANCH}-${SAFE_VER}-KernelSU-Droidspaces-${DATE_TAG}.zip"
ZIP_PATH="$DIST_DIR/$ZIP_NAME"

echo "[pack] Creating $ZIP_PATH..."
pushd "$AK3_DIR" >/dev/null
zip -r9 "$ZIP_PATH" . -x '*.git*' 'README.md' '*placeholder'
popd >/dev/null

pushd "$DIST_DIR" >/dev/null
sha256sum "$ZIP_NAME" > "${ZIP_NAME}.sha256"
popd >/dev/null

echo "[pack] Done!"
ls -lh "$ZIP_PATH" "${ZIP_PATH}.sha256"
cat "${ZIP_PATH}.sha256"

cat >> "$WORK_DIR/build_meta.env" <<EOF
ZIP_NAME=${ZIP_NAME}
ZIP_PATH=${ZIP_PATH}
EOF
