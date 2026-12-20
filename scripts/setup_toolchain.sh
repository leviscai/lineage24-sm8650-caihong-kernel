#!/usr/bin/env bash
# ==============================================================================
# Downloads official AOSP Clang (LLVM) toolchain for Android 14 / GKI 6.1 builds.
# Supports custom CLANG_URL override or auto-selects a verified AOSP release.
# ==============================================================================
set -euo pipefail

LOG_TAG="toolchain"
# shellcheck source=scripts/lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

TOOLCHAIN_DIR="${1:-$REPO_ROOT/work/toolchain}"
CLANG_URL="${CLANG_URL:-}"

if [ -x "$TOOLCHAIN_DIR/bin/clang" ]; then
  log "Reusing existing Clang at $TOOLCHAIN_DIR: $("$TOOLCHAIN_DIR/bin/clang" --version | head -n 1)"
  exit 0
fi

# Verified AOSP Clang candidates (newest tested for LineageOS 6.1 first)
CANDIDATES=(
  "https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/refs/heads/main/clang-r547379.tar.gz"
  "https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/refs/heads/main/clang-r536225.tar.gz"
  "https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/refs/heads/main/clang-r530567.tar.gz"
  "https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/refs/heads/android14-release/clang-r487747c.tar.gz"
)

if [ -n "$CLANG_URL" ]; then
  CANDIDATES=("$CLANG_URL")
fi

# Stage archive & extraction on the same filesystem as TOOLCHAIN_DIR so mv is atomic
# and never exhausts a small /tmp tmpfs.
TOOLCHAIN_PARENT="$(abs_dir "$(dirname "$TOOLCHAIN_DIR")")"
TMP_ARCHIVE="$(mktemp "$TOOLCHAIN_PARENT/.aosp-clang-XXXXXX.tar.gz")"
TMP_STAGE="$(mktemp -d "$TOOLCHAIN_PARENT/.aosp-clang-stage-XXXXXX")"
trap 'rm -rf "$TMP_ARCHIVE" "$TMP_STAGE"' EXIT

DOWNLOADED=0
CAND_IDX=0
IS_PRIMARY=0
for url in "${CANDIDATES[@]}"; do
  log "Trying: $url"
  if curl -fLSs --connect-timeout 15 --max-time 600 --retry 3 --retry-delay 5 -o "$TMP_ARCHIVE" "$url"; then
    DOWNLOADED=1
    [ "$CAND_IDX" -eq 0 ] && IS_PRIMARY=1
    break
  fi
  CAND_IDX=$((CAND_IDX + 1))
  warn "Failed to fetch $url, trying next candidate..."
done

[ "$DOWNLOADED" -eq 1 ] || die "Could not download any AOSP Clang archive."

log "Extracting Clang into $TOOLCHAIN_DIR..."
tar -xzf "$TMP_ARCHIVE" -C "$TMP_STAGE"
[ -x "$TMP_STAGE/bin/clang" ] || die "clang binary not found after extraction."
printf '%s\n' "$IS_PRIMARY" > "$TMP_STAGE/.clang_is_primary"

rm -rf "$TOOLCHAIN_DIR"
mv "$TMP_STAGE" "$TOOLCHAIN_DIR"

log "Ready: $("$TOOLCHAIN_DIR/bin/clang" --version | head -n 1)"
