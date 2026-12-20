#!/system/bin/sh
# Optional KernelSU service.d boot-time tuning script for GKI 6.1 UFS devices
# Install: cp 99-caihong-tune.sh /data/adb/service.d/ && chmod 755 /data/adb/service.d/99-caihong-tune.sh

# Wait for Android boot completion (bounded to 120s)
WAIT_SECS=0
while [ "$(getprop sys.boot_completed 2>/dev/null)" != "1" ]; do
  [ "$WAIT_SECS" -ge 120 ] && break
  sleep 2
  WAIT_SECS=$((WAIT_SECS + 2))
done
# Let vendor post_boot scripts finish after boot_completed=1 so they don't overwrite read_ahead_kb / THP
sleep 15

# UFS I/O scheduler (kyber) for non-removable SCSI disks
for d in /sys/block/sd*; do
  [ -w "$d/queue/scheduler" ] || continue
  [ "$(cat "$d/removable" 2>/dev/null)" = "1" ] && continue
  if grep -q kyber "$d/queue/scheduler" 2>/dev/null; then
    echo kyber > "$d/queue/scheduler" 2>/dev/null
  fi
  [ -w "$d/queue/iosched/read_lat_nsec" ] && echo 1000000 > "$d/queue/iosched/read_lat_nsec" 2>/dev/null
  [ -w "$d/queue/iosched/write_lat_nsec" ] && echo 5000000 > "$d/queue/iosched/write_lat_nsec" 2>/dev/null
  [ -w "$d/queue/read_ahead_kb" ] && echo 128 > "$d/queue/read_ahead_kb" 2>/dev/null
  [ -w "$d/queue/add_random" ] && echo 0 > "$d/queue/add_random" 2>/dev/null
done

# Align read_ahead_kb on dm-* block layers (e.g. /data f2fs) instead of stock 512 KB
for d in /sys/block/dm-*; do
  [ -w "$d/queue/read_ahead_kb" ] && echo 128 > "$d/queue/read_ahead_kb" 2>/dev/null
done

# Configure ZRAM: 8 GB with lz4 (fast low-latency decompression for 12-16 GB RAM)
TARGET_ZRAM_ALG="lz4"
TARGET_ZRAM_BYTES=8589934592
if command -v swapoff >/dev/null 2>&1 && command -v mkswap >/dev/null 2>&1 && command -v swapon >/dev/null 2>&1; then
  if [ -w /sys/block/zram0/comp_algorithm ] && grep -q "$TARGET_ZRAM_ALG" /sys/block/zram0/comp_algorithm 2>/dev/null; then
    CUR_SIZE="$(cat /sys/block/zram0/disksize 2>/dev/null || echo 0)"
    if ! grep -q "\[${TARGET_ZRAM_ALG}\]" /sys/block/zram0/comp_algorithm 2>/dev/null || [ "$CUR_SIZE" != "$TARGET_ZRAM_BYTES" ]; then
      swapoff /dev/block/zram0 2>/dev/null || true
      if ! grep -q '/zram0' /proc/swaps 2>/dev/null; then
        echo 1 > /sys/block/zram0/reset 2>/dev/null || true
        echo "$TARGET_ZRAM_ALG" > /sys/block/zram0/comp_algorithm 2>/dev/null || true
        if ! echo "$TARGET_ZRAM_BYTES" > /sys/block/zram0/disksize 2>/dev/null; then
          [ "${CUR_SIZE:-0}" -gt 0 ] 2>/dev/null && echo "$CUR_SIZE" > /sys/block/zram0/disksize 2>/dev/null || true
        fi
        if mkswap /dev/block/zram0 >/dev/null 2>&1; then
          swapon /dev/block/zram0 >/dev/null 2>&1 || true
        fi
      fi
    fi
  fi
fi

# VM tuning for ZRAM + UFS 3.1 + MGLRU (keep stock swappiness=100 & vfs_cache_pressure=100)
[ -w /proc/sys/vm/page-cluster ] && echo 0 > /proc/sys/vm/page-cluster 2>/dev/null
[ -w /proc/sys/vm/dirty_background_bytes ] && echo 67108864 > /proc/sys/vm/dirty_background_bytes 2>/dev/null
[ -w /proc/sys/vm/dirty_bytes ] && echo 268435456 > /proc/sys/vm/dirty_bytes 2>/dev/null
[ -w /proc/sys/vm/watermark_boost_factor ] && echo 0 > /proc/sys/vm/watermark_boost_factor 2>/dev/null

# Scheduler & uclamp: disable schedstats overhead & prioritize top-app/camera latency (no CPU caps)
[ -w /proc/sys/kernel/sched_schedstats ] && echo 0 > /proc/sys/kernel/sched_schedstats 2>/dev/null
[ -w /dev/cpuctl/top-app/cpu.uclamp.latency_sensitive ] && echo 1 > /dev/cpuctl/top-app/cpu.uclamp.latency_sensitive 2>/dev/null
[ -w /dev/cpuctl/camera-daemon/cpu.uclamp.latency_sensitive ] && echo 1 > /dev/cpuctl/camera-daemon/cpu.uclamp.latency_sensitive 2>/dev/null

# Networking: BBR + FQ, 8 MB socket/TCP max buffers (QUIC/WireGuard/BBR), no idle cwnd reset
[ -w /proc/sys/net/core/default_qdisc ] && echo fq > /proc/sys/net/core/default_qdisc 2>/dev/null
[ -w /proc/sys/net/ipv4/tcp_congestion_control ] && echo bbr > /proc/sys/net/ipv4/tcp_congestion_control 2>/dev/null
[ -w /proc/sys/net/ipv4/tcp_fastopen ] && echo 3 > /proc/sys/net/ipv4/tcp_fastopen 2>/dev/null
[ -w /proc/sys/net/ipv4/tcp_ecn ] && echo 2 > /proc/sys/net/ipv4/tcp_ecn 2>/dev/null
[ -w /proc/sys/net/ipv4/tcp_mtu_probing ] && echo 1 > /proc/sys/net/ipv4/tcp_mtu_probing 2>/dev/null
[ -w /proc/sys/net/ipv4/tcp_slow_start_after_idle ] && echo 0 > /proc/sys/net/ipv4/tcp_slow_start_after_idle 2>/dev/null
[ -w /proc/sys/net/core/rmem_max ] && echo 8388608 > /proc/sys/net/core/rmem_max 2>/dev/null
[ -w /proc/sys/net/core/wmem_max ] && echo 8388608 > /proc/sys/net/core/wmem_max 2>/dev/null
[ -w /proc/sys/net/ipv4/tcp_rmem ] && echo "4096 1048576 8388608" > /proc/sys/net/ipv4/tcp_rmem 2>/dev/null
[ -w /proc/sys/net/ipv4/tcp_wmem ] && echo "4096 1048576 8388608" > /proc/sys/net/ipv4/tcp_wmem 2>/dev/null

# Container & desktop workload limits
[ -w /proc/sys/fs/inotify/max_user_watches ] && echo 524288 > /proc/sys/fs/inotify/max_user_watches 2>/dev/null
[ -w /proc/sys/fs/inotify/max_user_instances ] && echo 1024 > /proc/sys/fs/inotify/max_user_instances 2>/dev/null
[ -w /proc/sys/vm/max_map_count ] && echo 1048576 > /proc/sys/vm/max_map_count 2>/dev/null

# MGLRU & THP (madvise)
[ -w /sys/kernel/mm/lru_gen/enabled ] && echo y > /sys/kernel/mm/lru_gen/enabled 2>/dev/null
[ -w /sys/kernel/mm/lru_gen/min_ttl_ms ] && echo 1000 > /sys/kernel/mm/lru_gen/min_ttl_ms 2>/dev/null
[ -w /sys/kernel/mm/transparent_hugepage/enabled ] && echo madvise > /sys/kernel/mm/transparent_hugepage/enabled 2>/dev/null
[ -w /sys/kernel/mm/transparent_hugepage/defrag ] && echo defer+madvise > /sys/kernel/mm/transparent_hugepage/defrag 2>/dev/null

# Allow non-root apps (Winlator/Mobox) to open /dev/ntsync under SELinux Enforcing
if [ -c /dev/ntsync ]; then
  chmod 0666 /dev/ntsync 2>/dev/null || true
  if [ -x /data/adb/ksud ]; then
    /data/adb/ksud sepolicy patch "type ntsync_device dev_type" >/dev/null 2>&1 || true
    if /data/adb/ksud sepolicy patch "allow untrusted_app_all ntsync_device chr_file { getattr open read write ioctl }" >/dev/null 2>&1; then
      chcon u:object_r:ntsync_device:s0 /dev/ntsync 2>/dev/null || true
    fi
  fi
fi
