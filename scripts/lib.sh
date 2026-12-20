#!/usr/bin/env bash
# ==============================================================================
# Shared shell helpers for build, patch, KMI verification, and packaging scripts.
# Sourced by scripts/*.sh — not intended to be executed directly.
# ==============================================================================

LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$LIB_DIR/.." && pwd)"

log()  { printf '[%s] %s\n' "${LOG_TAG:-build}" "$*"; }
warn() { printf '[%s] WARN: %s\n' "${LOG_TAG:-build}" "$*" >&2; }
die()  { printf '[%s] ERROR: %s\n' "${LOG_TAG:-build}" "$*" >&2; exit 1; }

is_true() {
  case "${1:-}" in
    1|[Tt][Rr][Uu][Ee]|[Yy][Ee][Ss]|[Oo][Nn]) return 0 ;;
    *) return 1 ;;
  esac
}

load_device_conf() {
  local conf="${DEVICE_CONF:-$REPO_ROOT/device.conf}"
  [ -f "$conf" ] || die "Device config not found: $conf"
  # shellcheck disable=SC1090
  source "$conf"
}

abs_dir() {
  local dir="$1"
  mkdir -p "$dir"
  (cd "$dir" && pwd)
}

# Safely set or disable a Kconfig option in a defconfig file without sed/awk escaping hazards.
# Supports: set_defconfig_opt <file> <CONFIG_FOO> <y|m|n|value>
set_defconfig_opt() {
  local file="$1"
  local key="$2"
  local val="$3"
  local target_line

  if [ "$val" = "n" ]; then
    target_line="# ${key} is not set"
  else
    target_line="${key}=${val}"
  fi

  local tmp
  tmp="$(mktemp "${TMPDIR:-/tmp}/defconfig-XXXXXX")"

  OPT_KEY="$key" OPT_LINE="$target_line" awk '
    BEGIN {
      key = ENVIRON["OPT_KEY"]
      target = ENVIRON["OPT_LINE"]
      pat = "^(# )?" key "(=.*| is not set)$"
    }
    $0 ~ pat { next }
    { print }
    END { print target }
  ' "$file" > "$tmp"

  mv "$tmp" "$file"
}

# Apply a .conf fragment to a defconfig file.
# Supports CONFIG_FOO=y|m|n|value and "# CONFIG_FOO is not set".
apply_config_file() {
  local defconfig="$1"
  local conf_file="$2"
  local applied=0
  local raw_line line key val

  [ -f "$defconfig" ] || die "Defconfig not found: $defconfig"
  [ -f "$conf_file" ] || die "Config file not found: $conf_file"

  while IFS= read -r raw_line || [ -n "$raw_line" ]; do
    line="${raw_line#"${raw_line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"
    [ -z "$line" ] && continue

    if [[ "$line" =~ ^#[[:space:]]*(CONFIG_[A-Za-z0-9_]+)[[:space:]]+is[[:space:]]+not[[:space:]]+set$ ]]; then
      set_defconfig_opt "$defconfig" "${BASH_REMATCH[1]}" "n"
      applied=$((applied + 1))
    elif [[ "$line" == \#* ]]; then
      continue
    elif [[ "$line" =~ ^(CONFIG_[A-Za-z0-9_]+)=(.+)$ ]]; then
      key="${BASH_REMATCH[1]}"
      val="${BASH_REMATCH[2]}"
      set_defconfig_opt "$defconfig" "$key" "$val"
      applied=$((applied + 1))
    else
      warn "Ignoring unrecognized line in $conf_file: $line"
    fi
  done < "$conf_file"

  printf '%s' "$applied"
}

# Download and idempotently apply a unified patch to a kernel tree.
# Optional 4th argument verifies the downloaded patch SHA256 before applying.
# Returns non-zero on failure so callers can print contextual hints before exiting.
apply_remote_patch() {
  local kernel_dir="$1"
  local url="$2"
  local name="$3"
  local expected_sha="${4:-}"
  local tmp_patch tmp_err

  tmp_patch="$(mktemp "${TMPDIR:-/tmp}/patch-XXXXXX.patch")"
  tmp_err="$(mktemp "${TMPDIR:-/tmp}/patch-err-XXXXXX.log")"
  log "Downloading patch: $name"
  if ! curl -fLSs --connect-timeout 15 --max-time 120 --retry 3 --retry-delay 5 -o "$tmp_patch" "$url"; then
    rm -f "$tmp_patch" "$tmp_err"
    printf '[%s] ERROR: Failed to download %s from %s\n' "${LOG_TAG:-build}" "$name" "$url" >&2
    return 1
  fi

  local actual_sha
  actual_sha="$(sha256sum "$tmp_patch" | awk '{print $1}')"
  if [ -n "$expected_sha" ]; then
    if [ "$actual_sha" != "$expected_sha" ]; then
      rm -f "$tmp_patch" "$tmp_err"
      printf '[%s] ERROR: SHA256 mismatch for %s (expected %s, got %s)\n' "${LOG_TAG:-build}" "$name" "$expected_sha" "$actual_sha" >&2
      return 1
    fi
    log "Verified SHA256 for $name ($actual_sha)."
  else
    log "Patch $name SHA256: $actual_sha"
  fi
  if [ -n "${PATCH_SHA_LOG:-}" ]; then
    printf '%s\t%s\n' "$name" "$actual_sha" >> "$PATCH_SHA_LOG"
  fi

  local rc=0
  pushd "$kernel_dir" >/dev/null
  if patch -p1 --dry-run < "$tmp_patch" >"$tmp_err" 2>&1; then
    log "Applying $name..."
    patch -p1 < "$tmp_patch" || rc=$?
  elif patch -p1 -R --dry-run --silent < "$tmp_patch" >/dev/null 2>&1; then
    log "$name already applied, skipping."
  else
    rc=2
  fi
  popd >/dev/null

  if [ "$rc" -eq 2 ]; then
    printf '[%s] ERROR: Patch %s failed dry-run against %s:\n' "${LOG_TAG:-build}" "$name" "$kernel_dir" >&2
    sed -n '1,40p' "$tmp_err" >&2
    rm -f "$tmp_patch" "$tmp_err"
    return 2
  elif [ "$rc" -ne 0 ]; then
    rm -f "$tmp_patch" "$tmp_err"
    printf '[%s] ERROR: Patch %s failed to apply (exit %s).\n' "${LOG_TAG:-build}" "$name" "$rc" >&2
    return "$rc"
  fi

  rm -f "$tmp_patch" "$tmp_err"
  return 0
}

# Idempotently set a shell-escaped KEY=VALUE entry in a metadata env file.
meta_set() {
  local file="$1"
  local key="$2"
  local val="$3"
  local escaped
  printf -v escaped '%q' "$val"

  mkdir -p "$(dirname "$file")"
  touch "$file"

  local tmp
  tmp="$(mktemp "${TMPDIR:-/tmp}/meta-XXXXXX")"
  META_KEY="$key" META_ENTRY="${key}=${escaped}" awk '
    BEGIN {
      prefix = ENVIRON["META_KEY"] "="
      entry = ENVIRON["META_ENTRY"]
      found = 0
    }
    index($0, prefix) == 1 {
      if (!found) {
        print entry
        found = 1
      }
      next
    }
    { print }
    END {
      if (!found) print entry
    }
  ' "$file" > "$tmp"
  mv "$tmp" "$file"
}
