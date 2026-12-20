#!/usr/bin/env bash
# ==============================================================================
# Downloads official AOSP Clang (LLVM) toolchain for Android 14 / GKI 6.1 builds.
# Supports custom CLANG_URL override or auto-selects a verified AOSP release.
# ==============================================================================
set -euo pipefail

TOOLCHAIN_DIR="${1:-$PWD/work/toolchain}"
CLANG_URL="${CLANG_URL:-}"

if [ -x "$TOOLCHAIN_DIR/bin/clang" ]; then
  echo "[toolchain] Reusing existing Clang at $TOOLCHAIN_DIR:"
  "$TOOLCHAIN_DIR/bin/clang" --version | head -n 1
  exit 0
fi

mkdir -p "$TOOLCHAIN_DIR"

# Verified AOSP Clang candidates (newest tested for LineageOS sm8650 6.1 first)
CANDIDATES=(
  "https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/refs/heads/main/clang-r547379.tar.gz"
  "https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/refs/heads/main/clang-r536225.tar.gz"
  "https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/refs/heads/main/clang-r530567.tar.gz"
  "https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/refs/heads/android14-release/clang-r487747c.tar.gz"
)

if [ -n "$CLANG_URL" ]; then
  CANDIDATES=("$CLANG_URL")
fi

TMP_ARCHIVE="$(mktemp ${TMPDIR:-/tmp}/aosp-clang-XXXXXX.tar.gz)"
trap 'rm -f "$TMP_ARCHIVE"' EXIT

DOWNLOADED=0
for url in "${CANDIDATES[@]}"; do
  echo "[toolchain] Trying: $url"
  if curl -fL --retry 3 --retry-delay 5 -o "$TMP_ARCHIVE" "$url"; then
    DOWNLOADED=1
    break
  fi
  echo "[toolchain] Failed to fetch $url, trying next candidate..."
done

if [ "$DOWNLOADED" -ne 1 ]; then
  echo "[toolchain] ERROR: Could not download any AOSP Clang archive." >&2
  exit 1
fi

echo "[toolchain] Extracting Clang into $TOOLCHAIN_DIR..."
tar -xzf "$TMP_ARCHIVE" -C "$TOOLCHAIN_DIR"

if [ ! -x "$TOOLCHAIN_DIR/bin/clang" ]; then
  echo "[toolchain] ERROR: clang binary not found after extraction." >&2
  exit 1
fi

echo "[toolchain] Ready: $("$TOOLCHAIN_DIR/bin/clang" --version | head -n 1)"
