# LineageOS 24+ SM8650 Kernel Builder (`caihong` / OnePlus Pad 2)

[![Device](https://img.shields.io/badge/Device-OnePlus%20Pad%202%20(caihong)-red?style=flat-square)](#supported-device)
[![ROM](https://img.shields.io/badge/ROM-LineageOS%2024%2B-167C80?style=flat-square)](#supported-device)
[![Kernel](https://img.shields.io/badge/GKI-6.1%20LTS%20(SM8650)-blue?style=flat-square)](#features)
[![Root](https://img.shields.io/badge/Root-Official%20KernelSU-orange?style=flat-square)](#features)
[![License: Unlicense](https://img.shields.io/badge/License-Unlicense-brightgreen?style=flat-square)](LICENSE)

A minimal, reproducible, kABI-safe GitHub Actions kernel builder for **OnePlus Pad 2 (`caihong` / `OPD2403` / `OPD2404`)** running **LineageOS 24+** (`android14-6.1` GKI / Qualcomm SM8650).

Designed to deliver **official KernelSU**, **full kABI-safe Droidspaces container support**, **root-only NTSync**, and carefully audited mainline Linux 6.1 capabilities without breaking prebuilt `vendor_dlkm` modules or sacrificing stock stability.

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
- **Droidspaces (Full GKI 6.1 kABI-safe set):**
  - Automatic GKI 6.1 `SYSVIPC` kABI padding patch (`001.GKI-below-6.12-fix_sysvipc_kabi_6_7_8.patch`, with `_1_2_3` and `_3_4_5` fallback selectors).
  - Full namespace & container stack: `SYSVIPC`, `POSIX_MQUEUE`, `IPC_NS`, `PID_NS`, `USER_NS`, `DEVTMPFS`, `MACVLAN`, `IP6_NF_NAT`, `IP6_NF_TARGET_MASQUERADE`, `NETFILTER_XT_MATCH_ADDRTYPE`, UFW/Fail2Ban netfilter & `IP_SET` (`HASH_IP`, `HASH_NET`, `HASH_IPPORT`, `HASH_NETPORT`, `BITMAP_IP`), `TMPFS` POSIX ACL/xattr, `FHANDLE` (for `systemd` inside containers), `BINFMT_MISC` (transparent Box64/FEX/QEMU execution), and `VXLAN`.

### Gaming & Synchronization
- **NTSync (`/dev/ntsync`, optional, root-only):** Backported via [`WildKernels/kernel_patches`](https://github.com/WildKernels/kernel_patches) for Android 14 / 6.1. Uses standard root-only permissions (no `0666` or SELinux weakening).

### Audited Mainline Linux 6.1 Extras (`config/extras.conf`)
Every option in `extras.conf` exists in mainline Linux 6.1 and is audited to preserve GKI 6.1 kABI compatibility:
- **Networking & Tunnels:** `TCP BBR` + `FQ` default qdisc, `FQ_CODEL`, `CAKE`, `PIE`, `TCP Westwood`, `TTL`/`HL` targets, built-in `WireGuard`, `VXLAN`, `IPVLAN`, `MACVTAP`, `GENEVE`, `GRE`, `IPIP`, `INET_TCP_DIAG`/`UDP_DIAG`, and full `nftables` (`NF_TABLES` + `NFT_NAT`/`MASQ`/`COMPAT`/`TPROXY`/`SOCKET`/`FIB`/`LIMIT`/`QUOTA`/`HASH`/`LOG`/`OBJREF` for sing-box/mihomo/Tailscale).
- **Storage & I/O:** `USB_UAS` (UASP for high-speed external USB-C drives), `Kyber` and `BFQ` I/O schedulers (runtime-selectable), `NBD` (Network Block Device), `BLK_DEV_SR` (USB optical/ISO drives).
- **Filesystems & NLS:** `NLS_UTF8`/`CODEPAGE_437`/`ISO8859_1`, `NTFS3` (LZX/XPRESS, 64-bit cluster, POSIX ACL), `Btrfs` (+POSIX ACL), `XFS` (+POSIX ACL), `exFAT`, `SquashFS` (LZ4/ZSTD/XZ/xattr), `ISO9660` (`Joliet` + `ZISOFS`), `UDF`, `AutoFS`, `CIFS` (SMB3 + xattr), `NFSv4.0/4.1/4.2`.
- **Crypto & `AF_ALG`:** `Serpent`, `Twofish`, `LRW`, `Whirlpool`, `RIPEMD-160`, `Camellia`, `SHA3`, `BLAKE2b`, `xxHash`, and userspace `AF_ALG` (`HASH`/`SKCIPHER`/`AEAD`).
- **Memory Management:** `MGLRU` (`CONFIG_LRU_GEN_ENABLED`), `THP` (`madvise`), and `DAMON` (`DAMON_PADDR` + `DAMON_RECLAIM`).
- **Input & Peripherals:** `UHID`, `INPUT_UINPUT` (Sunshine/Moonlight & virtual input), USB-Ethernet (`r8152`, `rtl8153_ecm`, `ax88179_178a`, `ax8817x`, `cdc_ether`, `rndis_host`), USB-Serial/UART (`cp210x`, `ch341`, `ftdi_sio`, `pl2303`, `cdc_acm`), Logitech Unifying/Bolt (`HID_LOGITECH_HIDPP`), Drawing Tablets & Keyboards (`HID_UCLOGIC`, `HID_APPLE`, `HID_LENOVO`), and Gamepads (Xbox `xpad`/`xpad_ff`, Sony/DualSense, Microsoft, Nintendo).

### Fast, Reproducible CI Pipeline
- **Least-Privilege Security:** Compilation runs in a strictly read-only job (`permissions: contents: read`); publishing runs in a separate `release` job with `contents: write`.
- **Parallel Cloning & Pinning:** Clones kernel and modules trees in parallel with optional commit SHA/tag pinning (`kernel_ref`, `modules_ref`, `ksu_ref`).
- **Caching & Reproducibility:** AOSP Clang toolchain cache, config/toolchain-hashed `ccache` & `ld.lld` **ThinLTO cache** (`cache_size_bytes=2g:prune_after=168h`), deterministic `SOURCE_DATE_EPOCH`/`KBUILD_BUILD_*`/`ZERO_AR_DATE=1`, and normalized `zip -X` AnyKernel3 packaging.
- **Full LTO Runner Memory Boost:** Automatically configures 24 GB `zstd` ZRAM + up to 32 GB NVMe swapfile on GitHub runners when `lto_mode=full` is selected.
- **Pre- & Post-Build Verification Gates:** Captures stock `config.base` to generate `config.diff`, audits for silent `=m` fallbacks and stock `=m → =y` promotions, enforces fail-fast `pahole`/kABI/`DEVTMPFS_MOUNT` guards, and runs `scripts/verify_kmi.sh` (compiled `Image` banner/`vermagic`, `symvers` CRCs, GKI KMI coverage, `vmlinux` `.BTF` section, and `System.map`).
- **Release Provenance & Helper Scripts:** Publishes `AnyKernel3-*.zip`, `config.diff`, `SHA256SUMS`, `build-info.json` (source commits, compiler, separate `Image`/`.zip` SHA-256, KMI/BTF status, run URL), `check_device.sh`, and `99-caihong-tune.sh`.
- **Maintenance Workflows:** Weekly/manual **Check Upstream Updates** workflow (no compile needed) and 1-click **Cleanup Build Caches**.

---

## kABI Safety Policy

GKI 6.1 devices load prebuilt vendor modules from `vendor_dlkm`. Modifying core kernel struct layouts breaks symbol CRCs and causes bootloops. This repository strictly enforces:

- **Hard-blocked (CI fails immediately if enabled):** `CONFIG_CFS_BANDWIDTH`, `CONFIG_CGROUP_PIDS`, `CONFIG_BRIDGE_NETFILTER`, `CONFIG_DEVTMPFS_MOUNT`.
- **Intentionally omitted:** `CONFIG_KSM` (alters `struct mm_struct` on 6.1), `CONFIG_VRF` (unverified struct impact), out-of-tree scheduler/kABI patches (`BORE`, `EEVDF`, `sched_ext`), `CONFIG_HZ` overrides, and custom ZRAM/charging hacks.
- **Stock defaults preserved:** Qualcomm `walt` CPU governor and Google's `CONFIG_RCU_LAZY=y` + `CONFIG_RCU_LAZY_DEFAULT_OFF=y`.

---

## Installation & Optional Helpers

> **Disclaimer:** Flashing custom kernels carries inherent risk. Always back up your stock `boot` partition before flashing.

1. Download the latest `AnyKernel3-caihong-*.zip` from the **Releases** page (or workflow **Artifacts**).
2. Flash the `.zip` using **Kernel Flasher**, **Horizon Kernel Flasher**, or a compatible custom recovery over LineageOS 24+.
3. Reboot and install the official **KernelSU Manager** app from [`tiann/KernelSU`](https://github.com/tiann/KernelSU/releases).
4. *(Optional)* Verify all kernel features, kCFI/module health, and active `wlan0` qdisc on-device:
   ```sh
   su -c sh check_device.sh
   ```
5. *(Optional)* Install the bundled KernelSU boot-time tuning script (`kyber` I/O for UFS 3.1, ZRAM `zstd`, `BBR` + `fq` incl. `wlan0`, `MGLRU`, `THP madvise`, inotify/mmap limits — leaves stock `vm.swappiness`, `vm.dirty_*`, and `iostats=1` untouched):
   ```sh
   su -c 'cp 99-caihong-tune.sh /data/adb/service.d/99-caihong-tune.sh && chmod 755 /data/adb/service.d/99-caihong-tune.sh'
   ```

The AnyKernel3 package only updates the GKI `Image` inside `boot` and does not touch `vendor_boot`, `dtbo`, or `vendor_dlkm`.

---

## Building Yourself (GitHub Actions)

1. **Fork** this repository (keep your fork **Public** to use GitHub's 4 vCPU / 16 GB RAM runners).
2. Open the **Actions** tab and select **Build LineageOS 24+ SM8650 (caihong) Kernel**.
3. Click **Run workflow** and configure inputs as needed:

| Input | Default | Description |
| --- | --- | --- |
| `lineage_branch` | `lineage-24.0` | LineageOS 24+ kernel/modules branch |
| `kernel_ref` | *(empty)* | Optional kernel commit SHA or tag (empty = branch `HEAD`) |
| `modules_ref` | *(empty)* | Optional modules commit SHA or tag (empty = branch `HEAD`) |
| `ksu_ref` | `main` | Official `tiann/KernelSU` branch or tag |
| `kabi_patch` | `..._6_7_8.patch` | Droidspaces GKI 6.1 kABI slot (`_6_7_8`, `_1_2_3`, `_3_4_5`) |
| `enable_ntsync` | `true` | Include root-only `/dev/ntsync` backport |
| `lto_mode` | `thin` | `thin` (fast + ThinLTO cache), `full` (max opt + ZRAM/swap), `none` (quick test) |
| `enable_o3` | `true` | Compile with Clang `-O3` (`false` = stock `-O2`) |
| `create_release` | `true` | Publish flashable `.zip`, `config.diff`, `SHA256SUMS`, `build-info.json`, and helper scripts |

Additional workflows in the **Actions** tab:
- **Check Upstream Updates** — compares latest LineageOS kernel/modules & KernelSU `HEAD` commits against your latest Release's `build-info.json` (runs weekly + on demand).
- **Cleanup Build Caches** — clears GitHub Actions caches in one click.

---

## Repository Structure

```text
.
├── .github/workflows/
│   ├── build.yml               # Main kernel build, KMI/BTF check & split-privilege release workflow
│   ├── check-upstream.yml      # Weekly/manual LineageOS & KernelSU update checker
│   └── cleanup-cache.yml       # One-click GitHub Actions cache cleaner
├── anykernel3/
│   └── anykernel.sh            # Minimal GKI 6.1 AnyKernel3 installer for caihong
├── config/
│   ├── droidspaces.conf        # All GKI 6.1 kABI-safe Droidspaces options
│   └── extras.conf             # Audited mainline Linux 6.1 extras
├── scripts/
│   ├── 99-caihong-tune.sh      # Optional KernelSU service.d boot tuning script
│   ├── apply_droidspaces.sh    # Applies kABI padding patch & droidspaces.conf
│   ├── apply_extras.sh         # Applies extras.conf & optional NTSync patches
│   ├── build.sh                # Parallel clone, diffconfig audit, deterministic ccache & build
│   ├── check_device.sh         # Post-flash on-device kernel, kCFI & module verification script
│   ├── pack_anykernel.sh       # Packages reproducible AnyKernel3 zip, config.diff & SHA256SUMS
│   ├── setup_ksu.sh            # Integrates official tiann/KernelSU
│   ├── setup_toolchain.sh      # Fetches official AOSP Clang toolchain
│   └── verify_kmi.sh           # Post-build Image banner, vermagic, BTF & symvers CRC gate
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
