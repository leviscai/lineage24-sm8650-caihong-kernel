# LineageOS 24+ SM8650 Kernel Builder (`caihong` / OnePlus Pad 2)

[![Device](https://img.shields.io/badge/Device-OnePlus%20Pad%202%20(caihong)-red?style=flat-square)](#supported-device)
[![ROM](https://img.shields.io/badge/ROM-LineageOS%2024%2B-167C80?style=flat-square)](#overview)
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
  - Full namespace & container stack: `SYSVIPC`, `POSIX_MQUEUE`, `IPC_NS`, `PID_NS`, `USER_NS`, `DEVTMPFS`, `MACVLAN`, `IP6_NF_NAT`, `IP6_NF_TARGET_MASQUERADE`, `NETFILTER_XT_MATCH_ADDRTYPE`, UFW/Fail2Ban netfilter & `IP_SET`, and `TMPFS` POSIX ACL/xattr.

### Gaming & Synchronization
- **NTSync (`/dev/ntsync`, optional, root-only):** Backported via [`WildKernels/kernel_patches`](https://github.com/WildKernels/kernel_patches) for Android 14 / 6.1. Uses standard root-only permissions (no `0666` or SELinux weakening).

### Audited Mainline Linux 6.1 Extras (`config/extras.conf`)
Every option in `extras.conf` exists in mainline Linux 6.1 and is audited to preserve GKI 6.1 kABI compatibility:
- **Networking:** `TCP BBR` + `FQ` default qdisc, `FQ_CODEL`, `CAKE`, `PIE`, `TCP Westwood`, `TTL`/`HL` targets, built-in `WireGuard`.
- **Storage & I/O:** `USB_UAS` (UASP for high-speed external USB-C drives), `Kyber` and `BFQ` I/O schedulers (runtime-selectable).
- **Filesystems:** `NTFS3` (with LZX/XPRESS), `Btrfs`, `exFAT`, `SquashFS` (LZ4 + ZSTD), `CIFS` (SMB3), `NFSv4`.
- **Memory Management:** `MGLRU` (`CONFIG_LRU_GEN_ENABLED`), `THP` (`madvise`), and `DAMON` (`DAMON_PADDR` + `DAMON_RECLAIM`).
- **Input & Peripherals:** `UHID`, `INPUT_UINPUT` (for Sunshine/Moonlight and virtual input), USB-Ethernet (`r8152`, `ax88179_178a`, `cdc_ether`, `rndis_host`), USB-Serial/UART (`cp210x`, `ch341`, `ftdi_sio`, `cdc_acm`), and Gamepads (Xbox `xpad`/`xpad_ff`, Sony/DualSense, Microsoft, Nintendo).

### Fast, Modern CI Pipeline
- **Caching:** AOSP Clang toolchain cache, tuned `ccache` (reproducible `KBUILD_BUILD_TIMESTAMP`), and `ld.lld` **ThinLTO cache** (`cache_size_bytes=2g:prune_after=168h`).
- **Fail-Fast Guards:** Verifies `pahole` (BTF), all required KernelSU/Droidspaces/NTSync config flags, and hard-aborts before compilation if any kABI-breaking option is enabled.
- **Compiler Options:** Toggleable Clang `-O3` (`KCFLAGS`) and selectable LTO modes (`thin` / `full` / `none`).
- **Observability & Maintenance:** Detailed GitHub Step Summary table, `concurrency` protection, and a 1-click **Cleanup Build Caches** workflow.

---

## kABI Safety Policy

GKI 6.1 devices load prebuilt vendor modules from `vendor_dlkm`. Modifying core kernel struct layouts breaks symbol CRCs and causes bootloops. This repository strictly enforces:

- **Hard-blocked (CI fails immediately if enabled):** `CONFIG_CFS_BANDWIDTH`, `CONFIG_CGROUP_PIDS`.
- **Intentionally omitted:** `CONFIG_KSM` (alters `struct mm_struct` on 6.1), out-of-tree scheduler/kABI patches (`BORE`, `EEVDF`, `sched_ext`), `CONFIG_HZ` overrides, and custom ZRAM/charging hacks.
- **Stock defaults preserved:** Qualcomm `walt` CPU governor and Google's `CONFIG_RCU_LAZY=y` + `CONFIG_RCU_LAZY_DEFAULT_OFF=y`.

---

## Installation

> **Disclaimer:** Flashing custom kernels carries inherent risk. Always back up your stock `boot` partition before flashing.

1. Download the latest `AnyKernel3-caihong-*.zip` from the **Releases** page (or workflow **Artifacts**).
2. Flash the `.zip` using **Kernel Flasher**, **Horizon Kernel Flasher**, or a compatible custom recovery over LineageOS 24+.
3. Reboot and install the official **KernelSU Manager** app from [`tiann/KernelSU`](https://github.com/tiann/KernelSU/releases).

The AnyKernel3 package only updates the GKI `Image` inside `boot` and does not touch `vendor_boot`, `dtbo`, or `vendor_dlkm`.

---

## Building Yourself (GitHub Actions)

1. **Fork** this repository (keep your fork **Public** to use GitHub's 4 vCPU / 16 GB RAM runners).
2. Open the **Actions** tab and select **Build LineageOS 24+ SM8650 (caihong) Kernel**.
3. Click **Run workflow** and configure inputs as needed:

| Input | Default | Description |
| --- | --- | --- |
| `lineage_branch` | `lineage-24.0` | LineageOS 24+ kernel/modules branch |
| `custom_ref` | *(empty)* | Optional commit SHA or tag (empty = branch `HEAD`) |
| `ksu_ref` | `main` | Official `tiann/KernelSU` branch or tag |
| `kabi_patch` | `..._6_7_8.patch` | Droidspaces GKI 6.1 kABI slot (`_6_7_8`, `_1_2_3`, `_3_4_5`) |
| `enable_ntsync` | `true` | Include root-only `/dev/ntsync` backport |
| `lto_mode` | `thin` | `thin` (fast + ThinLTO cache), `full` (max opt), `none` (quick test) |
| `enable_o3` | `true` | Compile with Clang `-O3` (`false` = stock `-O2`) |
| `create_release` | `true` | Publish flashable AnyKernel3 `.zip` + `.sha256` to GitHub Releases |

To clear build caches at any time, run the **Cleanup Build Caches** workflow from the **Actions** tab.

---

## Repository Structure

```text
.
├── .github/workflows/
│   ├── build.yml               # Main kernel build & release workflow
│   └── cleanup-cache.yml       # One-click GitHub Actions cache cleaner
├── anykernel3/
│   └── anykernel.sh            # Minimal GKI 6.1 AnyKernel3 installer for caihong
├── config/
│   ├── droidspaces.conf        # All GKI 6.1 kABI-safe Droidspaces options
│   └── extras.conf             # Audited mainline Linux 6.1 extras
├── scripts/
│   ├── apply_droidspaces.sh    # Applies kABI padding patch & droidspaces.conf
│   ├── apply_extras.sh         # Applies extras.conf & optional NTSync patches
│   ├── build.sh                # Orchestrates clone, config, fail-fast checks & build
│   ├── pack_anykernel.sh       # Packages AnyKernel3 zip + SHA256 checksum
│   ├── setup_ksu.sh            # Integrates official tiann/KernelSU
│   └── setup_toolchain.sh      # Fetches official AOSP Clang toolchain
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
