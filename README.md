# LineageOS 24+ SM8650 Kernel Builder (`caihong` / OnePlus Pad 2)

[![Device](https://img.shields.io/badge/Device-OnePlus%20Pad%202%20(caihong)-red?style=flat-square)](#supported-device)
[![ROM](https://img.shields.io/badge/ROM-LineageOS%2024%2B-167C80?style=flat-square)](#supported-device)
[![Kernel](https://img.shields.io/badge/GKI-6.1%20LTS%20(SM8650)-blue?style=flat-square)](#features)
[![Root](https://img.shields.io/badge/Root-Official%20KernelSU-orange?style=flat-square)](#features)
[![License: Unlicense](https://img.shields.io/badge/License-Unlicense-brightgreen?style=flat-square)](LICENSE)

Minimal, reproducible, 100% kABI-safe GitHub Actions and local kernel builder for **OnePlus Pad 2 (`caihong` / `OPD2403` / `OPD2404`)** running **LineageOS 24+** (`android14-6.1` GKI / Qualcomm SM8650) — designed around a single `device.conf` so it can be forked and adapted to any GKI 6.1 device in minutes.

Delivers **official KernelSU**, **full kABI-safe Droidspaces container support**, **root-only NTSync**, and a lean, audited set of mainline Linux 6.1 features without breaking prebuilt `vendor_dlkm` modules.

---

## Supported Device

- **Device:** OnePlus Pad 2 / OnePlus Pad Pro (`caihong`, `OPD2403`, `OPD2404`)
- **SoC:** Qualcomm Snapdragon 8 Gen 3 (`sm8650` / `pineapple`)
- **Target ROM:** LineageOS 24+ (`lineage-24.0` and newer)
- **Kernel Base:** [`LineageOS/android_kernel_oneplus_sm8650`](https://github.com/LineageOS/android_kernel_oneplus_sm8650) + [`android_kernel_oneplus_sm8650-modules`](https://github.com/LineageOS/android_kernel_oneplus_sm8650-modules)

---

## Features

### Root & Containerization
- **Official KernelSU (`tiann/KernelSU`):** Built-in GKI 6.1 integration (`main` by default, or any custom tag/branch via workflow input).
- **Droidspaces (`config/droidspaces.conf`):**
  - Automatic GKI 6.1 `SYSVIPC` kABI padding patch (`001.GKI-below-6.12-fix_sysvipc_kabi_6_7_8.patch`, with `_1_2_3` and `_3_4_5` fallback selectors).
  - Full namespace & container stack: `SYSVIPC`, `POSIX_MQUEUE`, `IPC_NS`, `PID_NS`, `USER_NS`, `DEVTMPFS`, `MACVLAN`, `IP6_NF_NAT`, `IP6_NF_TARGET_MASQUERADE`, `NETFILTER_XT_MATCH_ADDRTYPE`, UFW/Fail2Ban netfilter & `IP_SET` (`HASH_IP`, `HASH_NET`, `HASH_IPPORT`, `HASH_NETPORT`, `BITMAP_IP`), `TMPFS` POSIX ACL/xattr.

### Gaming & Synchronization
- **NTSync (`/dev/ntsync`, optional):** Backported via [`WildKernels/kernel_patches`](https://github.com/WildKernels/kernel_patches) for Android 14 / 6.1 with standard root-only permissions in the kernel (`0600`; the optional `99-caihong-tune.sh` script opens it to `0666` for non-root Winlator/Mobox).

### Lean Mainline Linux 6.1 Extras (`config/extras.conf`)
Every option exists in mainline Linux 6.1, preserves 100% GKI 6.1 kABI parity, and avoids any transitive stock `=m → =y` promotions (only the 3 explicitly requested USB-Serial/ACM drivers promote from `=m` to `=y`):
- **Networking:** `TCP BBR` + `FQ` (compiled-in defaults), `FQ_CODEL`, `CAKE`, built-in `WireGuard`, `VXLAN`, `INET_TCP_DIAG`/`UDP_DIAG`.
- **Container / Emulation Syscalls:** `FHANDLE`, `BINFMT_MISC`.
- **Storage & I/O:** `USB_UAS` (UASP for external USB-C drives), `Kyber` I/O scheduler (runtime-selectable).
- **Filesystems & NLS:** `NLS_UTF8`/`CODEPAGE_437`/`ISO8859_1`, `NTFS3` (LZX/XPRESS, 64-bit cluster, POSIX ACL), `Btrfs` (+POSIX ACL, `BLAKE2b`, `xxHash`), `exFAT`, `SquashFS` (LZ4/ZSTD/XZ/xattr), `CIFS` (SMB3 + xattr).
- **Memory Management:** `MGLRU` (`CONFIG_LRU_GEN_ENABLED`) and `THP` (`madvise`).
- **Input & Peripherals:** `UHID`, `INPUT_UINPUT`, USB-Serial/UART (`cp210x`, `ch341`, `ftdi_sio`, `pl2303`, `cdc_acm`), Logitech Unifying/Bolt (`HID_LOGITECH_HIDPP`), and Gamepads (Xbox `xpad`/`xpad_ff`, Sony/DualSense, Microsoft, Nintendo). USB-Ethernet adapters use stock GKI `system_dlkm` modules.

### Reproducible CI & Exact kABI Verification
- **Rolling Release Cache (`build-cache`):** Persists AOSP Clang, `ccache` (4 GB), and ThinLTO caches as `zstd -T0` tarballs in a single rolling prerelease (`build-cache`) — immune to GitHub Actions' 7-day cache expiry and 10 GB quota, with parallel restore/upload and automatic pruning of old Clang tarballs on toolchain updates.
- **Exact GKI STG CRC Gate (`scripts/verify_kmi.sh`):** Parses `android/abi_gki_aarch64.stg` and verifies every compiled `vmlinux.symvers` symbol CRC bit-for-bit against stock GKI 6.1 — failing immediately before packaging if even a single symbol drifts. Also verifies the embedded `Image` banner/`vermagic`, `vmlinux` `.BTF` section, and `System.map`.
- **Single-Source Config Audit:** Captures clean stock `config.base`, publishes `config.diff`, audits every option in `config/droidspaces.conf` and `config/extras.conf` for `=m` fallbacks and `=m → =y` promotions, uses `SOURCE_DATE_EPOCH`/`KBUILD_BUILD_VERSION=1`/`ZERO_AR_DATE=1`, packs sorted `zip -9 -X` AnyKernel3 archives, and writes `SHA256SUMS` + `build-info.json`.
- **Max-Speed Builds:** Ephemeral `/mnt` NVMe workspace (skips ~80s runner cleanup), universal ZRAM in all LTO modes (`zstd` 24 GB + NVMe overflow for `full`, `lz4` 16 GB for `thin`/`none`) with VM sysctl tuning, `HOSTCC=clang`/`HOSTLD=ld.lld`, `ccache` (`4G`, `compresslevel=1`, `inodecache`), 2 GB `ld.lld` ThinLTO cache, and parallel shallow cloning.
- **Maintenance Workflows:** Weekly/manual **Check Upstream Updates** and 1-click **Cleanup Build Caches**.

---

## kABI Safety Policy

GKI 6.1 devices load prebuilt vendor modules from `vendor_dlkm`. Any change to core kernel struct layouts breaks symbol CRCs and causes boot hangs. This repository strictly enforces:

- **Hard-blocked (CI fails immediately if enabled):** `CONFIG_CFS_BANDWIDTH`, `CONFIG_CGROUP_PIDS`, `CONFIG_BRIDGE_NETFILTER`, `CONFIG_NF_TABLES` (alters `struct sk_buff` & `struct net`), `CONFIG_IPVLAN` / `CONFIG_NET_L3_MASTER_DEV` (alters `struct net_device`), `CONFIG_DEVTMPFS_MOUNT`.
- **Intentionally omitted:** `CONFIG_KSM`, `CONFIG_VRF`, out-of-tree scheduler/kABI patches (`BORE`, `EEVDF`, `sched_ext`), `CONFIG_HZ` overrides, and custom ZRAM/charging hacks.
- **Stock defaults preserved:** `-O2` + `ThinLTO` build defaults, Qualcomm `walt` CPU governor, and `CONFIG_RCU_LAZY=y` + `CONFIG_RCU_LAZY_DEFAULT_OFF=y`.

---

## Installation & Optional Helpers

> **Disclaimer:** Flashing custom kernels carries inherent risk. Always back up your stock `boot` partition before flashing.

1. Download `AnyKernel3-caihong-*.zip` from **Releases** (or workflow **Artifacts**).
2. Flash the `.zip` via **Kernel Flasher**, **Horizon Kernel Flasher**, or custom recovery over LineageOS 24+.
3. Reboot and install the official **KernelSU Manager** from [`tiann/KernelSU`](https://github.com/tiann/KernelSU/releases).
4. *(Optional)* Verify kernel features, module health, kCFI, and `wlan0` qdisc on-device:
   ```sh
   su -c sh check_device.sh
   ```
5. *(Optional)* Install the bundled KernelSU boot-time tuning script (`kyber` I/O for UFS 3.1 + `read_ahead_kb=128` on `sd*`/`dm-*`, 8 GB `lz4` ZRAM, `vm.page-cluster=0`, `vm.dirty_background_bytes=64 MB` / `vm.dirty_bytes=256 MB`, `vm.watermark_boost_factor=0`, `sched_schedstats=0`, `uclamp` `top-app`/`camera-daemon` `latency_sensitive=1` with uncapped background, `BBR` + `fq` + 8 MB socket/TCP max buffers + `tcp_slow_start_after_idle=0`, `MGLRU`, `THP madvise`, inotify/mmap limits, `/dev/ntsync` `0666` for Winlator/Mobox — preserves stock `walt`, `vm.swappiness=100`, `vm.vfs_cache_pressure=100`, and `iostats=1`):
   ```sh
   su -c 'cp 99-caihong-tune.sh /data/adb/service.d/99-caihong-tune.sh && chmod 755 /data/adb/service.d/99-caihong-tune.sh'
   ```

AnyKernel3 only updates the GKI `Image` inside `boot` and never touches `vendor_boot`, `dtbo`, or `vendor_dlkm`.

---

## Building Yourself (GitHub Actions or Local)

### GitHub Actions
1. **Fork** this repository (keep your fork **Public** for 4 vCPU / 16 GB RAM GitHub runners).
2. Open **Actions** → **Build LineageOS 24+ GKI 6.1 Kernel** → **Run workflow**:

| Input | Default | Description |
| --- | --- | --- |
| `lineage_branch` | `lineage-24.0` | LineageOS 24+ kernel/modules branch |
| `kernel_ref` | *(empty)* | Optional kernel commit SHA or tag (empty = branch `HEAD`) |
| `ksu_ref` | `main` | Official `tiann/KernelSU` branch or tag |
| `kabi_patch` | `..._6_7_8.patch` | Droidspaces GKI 6.1 kABI slot (`_6_7_8`, `_1_2_3`, `_3_4_5`) |
| `enable_ntsync` | `true` | Include root-only `/dev/ntsync` backport |
| `lto_mode` | `thin` | `thin` (stock GKI default + cache), `full` (experimental + ZRAM/swap), `none` (quick test) |
| `enable_o3` | `false` | Experimental Clang `-O3` (`false` = stock `-O2`) |
| `create_release` | `true` | Publish `.zip`, `config.diff`, `SHA256SUMS`, `build-info.json`, and helper scripts |

### Local Build (Linux)
```bash
./scripts/build.sh
./scripts/verify_kmi.sh
./scripts/pack_anykernel.sh
```
Any variable from `device.conf` or `scripts/build.sh` can be overridden via environment (e.g. `LTO_MODE=none ENABLE_NTSYNC=0 ./scripts/build.sh`).

---

## Adapting for Another Device or Customizing

1. **Edit `device.conf`** — change `DEVICE_NAME`, `DEVICE_CODENAME`, `SOC_NAME`, `KERNEL_REPO`, `MODULES_REPO`, and `DEFCONFIG_FRAGMENTS`. All build, verification, packaging, and GitHub Actions workflows read `device.conf` automatically.
2. **Edit `anykernel3/anykernel.sh`** — update `device.name*` entries for your target device.
3. **Edit `config/droidspaces.conf` or `config/extras.conf`** — add `CONFIG_FOO=y`, disable options with `CONFIG_FOO=n` or `# CONFIG_FOO is not set`, and the pre-build audit + Step Summary automatically track your changes.

---

## Repository Structure

```text
.
├── device.conf                 # Single source of truth: device, SoC, repos, defconfig & kABI guards
├── .github/workflows/
│   ├── build.yml               # Main build, exact STG CRC gate & split-privilege release workflow
│   ├── check-upstream.yml      # Weekly/manual upstream commit checker (reads device.conf)
│   └── cleanup-cache.yml       # One-click GitHub Actions cache cleaner
├── anykernel3/
│   └── anykernel.sh            # Minimal GKI 6.1 AnyKernel3 installer
├── config/
│   ├── droidspaces.conf        # GKI 6.1 kABI-safe Droidspaces options
│   └── extras.conf             # Lean mainline Linux 6.1 extras
├── scripts/
│   ├── lib.sh                  # Shared helpers (config editor, patcher, metadata, logging)
│   ├── 99-caihong-tune.sh      # Optional KernelSU service.d boot tuning script
│   ├── apply_droidspaces.sh    # Applies kABI padding patch & droidspaces.conf
│   ├── apply_extras.sh         # Applies extras.conf & optional NTSync patches
│   ├── build.sh                # Clean/incremental clone, diffconfig audit, ccache & build
│   ├── check_device.sh         # Post-flash on-device kernel, kCFI & module verification script
│   ├── pack_anykernel.sh       # Packages reproducible AnyKernel3 zip, config.diff & SHA256SUMS
│   ├── setup_ksu.sh            # Integrates official tiann/KernelSU
│   ├── setup_toolchain.sh      # Fetches official AOSP Clang toolchain atomically
│   └── verify_kmi.sh           # Post-build exact STG CRC, Image banner, vermagic & BTF gate
├── LICENSE                     # The Unlicense (Public Domain)
└── README.md
```

---

## Credits

- **LineageOS** — [`android_kernel_oneplus_sm8650`](https://github.com/LineageOS/android_kernel_oneplus_sm8650) & [`android_kernel_oneplus_sm8650-modules`](https://github.com/LineageOS/android_kernel_oneplus_sm8650-modules)
- **KernelSU** — [`tiann/KernelSU`](https://github.com/tiann/KernelSU)
- **Droidspaces** — [`ravindu644/Droidspaces-OSS`](https://github.com/ravindu644/Droidspaces-OSS)
- **WildKernels** — [`AnyKernel3 (gki-2.0)`](https://github.com/WildKernels/AnyKernel3) & [`kernel_patches`](https://github.com/WildKernels/kernel_patches)
- **osm0sis** — Original [AnyKernel3](https://github.com/osm0sis/AnyKernel3) framework
- **AOSP** — Official Android Clang/LLVM prebuilt toolchain

---

## License

All build scripts, configurations, and workflow files in this repository are dedicated to the public domain under [**The Unlicense**](LICENSE). The Linux kernel sources fetched at build time remain licensed under their respective upstream licenses (GPLv2).
