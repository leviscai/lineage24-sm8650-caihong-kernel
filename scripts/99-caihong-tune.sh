#!/system/bin/sh
while [ "$(getprop sys.boot_completed)" != "1" ]; do sleep 2; done

for d in /sys/block/sd*; do
  [ -w "$d/queue/scheduler" ] || continue
  [ "$(cat "$d/removable" 2>/dev/null)" = "1" ] && continue
  grep -q kyber "$d/queue/scheduler" && echo kyber > "$d/queue/scheduler"
  [ -w "$d/queue/iosched/read_lat_nsec" ] && echo 1000000 > "$d/queue/iosched/read_lat_nsec"
  [ -w "$d/queue/iosched/write_lat_nsec" ] && echo 5000000 > "$d/queue/iosched/write_lat_nsec"
  [ -w "$d/queue/read_ahead_kb" ] && echo 128 > "$d/queue/read_ahead_kb"
  [ -w "$d/queue/add_random" ] && echo 0 > "$d/queue/add_random"
done

if [ -w /sys/block/zram0/comp_algorithm ] && grep -q zstd /sys/block/zram0/comp_algorithm; then
  if ! grep -q '\[zstd\]' /sys/block/zram0/comp_algorithm; then
    ZSIZE="$(cat /sys/block/zram0/disksize 2>/dev/null)"
    [ -z "$ZSIZE" ] || [ "$ZSIZE" = "0" ] && ZSIZE=6442450944
    if swapoff /dev/block/zram0 2>/dev/null; then
      echo 1 > /sys/block/zram0/reset
      echo zstd > /sys/block/zram0/comp_algorithm
      echo "$ZSIZE" > /sys/block/zram0/disksize
      mkswap /dev/block/zram0 >/dev/null 2>&1
      swapon /dev/block/zram0 >/dev/null 2>&1
    fi
  fi
fi

[ -w /proc/sys/net/core/default_qdisc ] && echo fq > /proc/sys/net/core/default_qdisc
command -v tc >/dev/null 2>&1 && tc qdisc replace dev wlan0 root fq 2>/dev/null
[ -w /proc/sys/net/ipv4/tcp_congestion_control ] && echo bbr > /proc/sys/net/ipv4/tcp_congestion_control
[ -w /proc/sys/net/ipv4/tcp_fastopen ] && echo 3 > /proc/sys/net/ipv4/tcp_fastopen
[ -w /proc/sys/net/ipv4/tcp_ecn ] && echo 2 > /proc/sys/net/ipv4/tcp_ecn
[ -w /proc/sys/net/ipv4/tcp_mtu_probing ] && echo 1 > /proc/sys/net/ipv4/tcp_mtu_probing

[ -w /proc/sys/fs/inotify/max_user_watches ] && echo 524288 > /proc/sys/fs/inotify/max_user_watches
[ -w /proc/sys/fs/inotify/max_user_instances ] && echo 1024 > /proc/sys/fs/inotify/max_user_instances
[ -w /proc/sys/vm/max_map_count ] && echo 1048576 > /proc/sys/vm/max_map_count

[ -w /sys/kernel/mm/lru_gen/enabled ] && echo y > /sys/kernel/mm/lru_gen/enabled
[ -w /sys/kernel/mm/lru_gen/min_ttl_ms ] && echo 1000 > /sys/kernel/mm/lru_gen/min_ttl_ms

[ -w /sys/kernel/mm/transparent_hugepage/enabled ] && echo madvise > /sys/kernel/mm/transparent_hugepage/enabled
[ -w /sys/kernel/mm/transparent_hugepage/defrag ] && echo defer+madvise > /sys/kernel/mm/transparent_hugepage/defrag
