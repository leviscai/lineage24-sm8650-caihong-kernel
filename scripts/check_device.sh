#!/system/bin/sh
# Post-flash verification script for GKI 6.1 LineageOS 24+ kernel
# Usage: su -c sh check_device.sh

PASS=0
WARN=0
FAIL=0

ok()   { PASS=$((PASS + 1)); printf "  [OK]   %s\n" "$1"; }
warn() { WARN=$((WARN + 1)); printf "  [WARN] %s\n" "$1"; }
fail() { FAIL=$((FAIL + 1)); printf "  [FAIL] %s\n" "$1"; }

echo "=== LineageOS 24+ GKI 6.1 Kernel Check ==="

# 1. Kernel Release & Vermagic
KREL="$(uname -r)"
echo ""
echo "[1] Kernel & Modules"
case "$KREL" in
  *-dirty*|*+) fail "Kernel release has dirty/+ suffix: $KREL" ;;
  *)           ok "Kernel release: $KREL" ;;
esac

if [ -r /proc/modules ]; then
  MOD_COUNT="$(wc -l < /proc/modules | tr -d ' ')"
  if [ "${MOD_COUNT:-0}" -gt 0 ]; then
    ok "Loaded vendor/kernel modules: $MOD_COUNT"
  else
    warn "No loadable modules listed in /proc/modules"
  fi
fi

if command -v dmesg >/dev/null 2>&1; then
  ABI_ERRS="$(dmesg 2>/dev/null | grep -iE 'disagrees about version of symbol|Unknown symbol|vermagic.*should be|cfi failure|kcfi.*(fail|err|violation|mismatch)' | head -n 5 || true)"
  if [ -z "$ABI_ERRS" ]; then
    ok "dmesg: zero module vermagic / symbol CRC / kCFI errors"
  else
    fail "dmesg reports module ABI or kCFI errors:"
    printf "%s\n" "$ABI_ERRS"
  fi
fi

# 2. KernelSU
echo ""
echo "[2] KernelSU"
if [ -x /data/adb/ksud ]; then
  KSU_VER="$(/data/adb/ksud -V 2>/dev/null || echo 'installed')"
  ok "ksud present: $KSU_VER"
elif [ -d /data/adb/ksu ]; then
  ok "/data/adb/ksu directory present"
else
  warn "KernelSU userspace (/data/adb/ksud) not detected"
fi

# 3. NTSync
echo ""
echo "[3] NTSync"
if [ -c /dev/ntsync ]; then
  PERM="$(stat -c '%a %U:%G' /dev/ntsync 2>/dev/null || ls -l /dev/ntsync)"
  ok "/dev/ntsync active ($PERM)"
else
  warn "/dev/ntsync not present (disabled at build time or not supported)"
fi

# 4. Droidspaces & kABI Config Guards
echo ""
echo "[4] Droidspaces & kABI Guards (/proc/config.gz)"
if [ -r /proc/config.gz ] && command -v zcat >/dev/null 2>&1; then
  CFG_TMP_DIR="/data/local/tmp"
  [ -w "$CFG_TMP_DIR" ] || CFG_TMP_DIR="${TMPDIR:-/tmp}"
  CFG_TMP="${CFG_TMP_DIR}/.kernel_cfg_$$"
  trap 'rm -f "$CFG_TMP"' EXIT INT TERM
  zcat /proc/config.gz > "$CFG_TMP" 2>/dev/null || true
  if [ -s "$CFG_TMP" ]; then
    for opt in CONFIG_SYSVIPC CONFIG_POSIX_MQUEUE CONFIG_IPC_NS CONFIG_PID_NS CONFIG_USER_NS CONFIG_DEVTMPFS CONFIG_MACVLAN CONFIG_IP6_NF_NAT CONFIG_TMPFS_XATTR CONFIG_KSU; do
      if grep -q "^${opt}=y$" "$CFG_TMP"; then
        ok "$opt=y"
      else
        fail "$opt is NOT enabled"
      fi
    done
    for bad in CONFIG_CFS_BANDWIDTH CONFIG_CGROUP_PIDS CONFIG_BRIDGE_NETFILTER CONFIG_NF_TABLES CONFIG_IPVLAN CONFIG_NET_L3_MASTER_DEV CONFIG_DEVTMPFS_MOUNT CONFIG_KSM; do
      if grep -qE "^${bad}=[ym]$" "$CFG_TMP"; then
        fail "Unsafe option enabled: $(grep -E "^${bad}=[ym]$" "$CFG_TMP" | head -n 1)"
      else
        ok "Guard: $bad disabled"
      fi
    done
  else
    warn "Failed to decompress /proc/config.gz"
  fi
  rm -f "$CFG_TMP"
else
  warn "/proc/config.gz unreadable (run as root with su -c)"
fi

# 5. Network Stack
echo ""
echo "[5] Network"
TCP_CC="$(cat /proc/sys/net/ipv4/tcp_congestion_control 2>/dev/null || echo 'n/a')"
QDISC="$(cat /proc/sys/net/core/default_qdisc 2>/dev/null || echo 'n/a')"
TFO="$(cat /proc/sys/net/ipv4/tcp_fastopen 2>/dev/null || echo 'n/a')"
ECN="$(cat /proc/sys/net/ipv4/tcp_ecn 2>/dev/null || echo 'n/a')"
[ "$TCP_CC" = "bbr" ] && ok "TCP congestion control: $TCP_CC" || warn "TCP congestion control: $TCP_CC"
[ "$QDISC" = "fq" ] && ok "Default qdisc: $QDISC" || warn "Default qdisc: $QDISC"
if command -v tc >/dev/null 2>&1 && [ -d /sys/class/net/wlan0 ]; then
  WLAN_QDISC="$(tc qdisc show dev wlan0 2>/dev/null | head -n 1 || true)"
  [ -n "$WLAN_QDISC" ] && ok "wlan0 qdisc: $WLAN_QDISC"
fi
ok "tcp_fastopen=$TFO | tcp_ecn=$ECN"

# 6. Storage & I/O Scheduler (all non-removable SCSI/UFS block devices)
echo ""
echo "[6] Storage & I/O"
FOUND_BLK=0
for d in /sys/block/sd*; do
  [ -r "$d/queue/scheduler" ] || continue
  [ "$(cat "$d/removable" 2>/dev/null)" = "1" ] && continue
  FOUND_BLK=1
  DEV="${d##*/}"
  SCHED="$(cat "$d/queue/scheduler")"
  RA="$(cat "$d/queue/read_ahead_kb" 2>/dev/null || echo 'n/a')"
  IOST="$(cat "$d/queue/iostats" 2>/dev/null || echo 'n/a')"
  ok "/dev/$DEV scheduler: $SCHED (read_ahead_kb=$RA, iostats=$IOST)"
done
[ "$FOUND_BLK" -eq 0 ] && warn "No non-removable /sys/block/sd* devices found"

# 7. Memory & ZRAM
echo ""
echo "[7] Memory & ZRAM"
bytes_to_mb() {
  val="$(cat "$1" 2>/dev/null | tr -dc '0-9')"
  if [ -n "$val" ]; then
    echo "$(( val / 1048576 ))"
  else
    echo "n/a"
  fi
}
if [ -r /sys/kernel/mm/lru_gen/enabled ]; then
  MGLRU="$(cat /sys/kernel/mm/lru_gen/enabled)"
  TTL="$(cat /sys/kernel/mm/lru_gen/min_ttl_ms 2>/dev/null || echo 'n/a')"
  case "$MGLRU" in
    0x0000|0|n|N) warn "MGLRU disabled ($MGLRU)" ;;
    *)            ok "MGLRU enabled=$MGLRU (min_ttl_ms=$TTL)" ;;
  esac
else
  warn "MGLRU sysfs not found"
fi
if [ -r /sys/kernel/mm/transparent_hugepage/enabled ]; then
  THP_VAL="$(cat /sys/kernel/mm/transparent_hugepage/enabled)"
  case "$THP_VAL" in
    *"[never]"*) warn "THP: $THP_VAL" ;;
    *)           ok "THP: $THP_VAL" ;;
  esac
fi
if [ -r /sys/block/zram0/comp_algorithm ]; then
  ZALG="$(cat /sys/block/zram0/comp_algorithm)"
  ZMB="$(bytes_to_mb /sys/block/zram0/disksize)"
  SWAP="$(cat /proc/sys/vm/swappiness 2>/dev/null || echo 'n/a')"
  PCLUSTER="$(cat /proc/sys/vm/page-cluster 2>/dev/null || echo 'n/a')"
  DBG_MB="$(bytes_to_mb /proc/sys/vm/dirty_background_bytes)"
  DB_MB="$(bytes_to_mb /proc/sys/vm/dirty_bytes)"
  ok "ZRAM: ${ZMB}MB | alg: $ZALG | swappiness=$SWAP | page-cluster=$PCLUSTER"
  ok "VM dirty limits: background=${DBG_MB}MB | max=${DB_MB}MB"
fi

echo ""
echo "=== Summary: PASS=$PASS | WARN=$WARN | FAIL=$FAIL ==="
[ "$FAIL" -eq 0 ]
