# LineageOS 24+ SM8650 (OnePlus Pad 2 / `caihong`) — Official KernelSU + Droidspaces

Minimalistic repository to build a stable GKI 6.1 kernel from **LineageOS 24+** (`LineageOS/android_kernel_oneplus_sm8650`) for **OnePlus Pad 2 (`caihong` / `oplus` `sm8650`)** with **Official KernelSU (`tiann/KernelSU`)** and **Droidspaces**.

Structured after **WildKernels/OnePlus_KernelSU_SUSFS** (clean `AnyKernel3 gki-2.0` packaging, strict kABI preservation) and **Numbersf/Action-Build** (fast `make` + `LLVM=1` + `ccache` build without slow `repo sync`).

## Repository Layout

```text
.
├── .github/workflows/build.yml   # GitHub Actions (workflow_dispatch + ccache + Release)
├── anykernel3/anykernel.sh       # Minimal GKI 2.0 AnyKernel3 script for caihong
├── config/droidspaces.conf       # All GKI 6.1 ABI-safe Droidspaces options
└── scripts/
    ├── setup_toolchain.sh        # Downloads & caches official AOSP Clang (LLVM)
    ├── apply_droidspaces.sh      # Applies Droidspaces kABI patch + in-place gki_defconfig edits
    ├── setup_ksu.sh              # Integrates official tiann/KernelSU + cleans protected exports
    ├── build.sh                  # Unified fast-build script (CI & local Linux)
    └── pack_anykernel.sh         # Builds flashable AnyKernel3 .zip + .sha256
```

## Droidspaces v7.6.0 Requirements Coverage

On stock LineageOS 24 (`caihong`), `droidspaces check` reports missing items — here is how this build resolves them:

- **`[MUST HAVE]` PID namespace** → `CONFIG_PID_NS=y` (+ `CONFIG_SYSVIPC=y`, `CONFIG_POSIX_MQUEUE=y`, `CONFIG_IPC_NS=y` protected by the mandatory kABI padding patch `001.GKI-below-6.12-fix_sysvipc_kabi_6_7_8.patch`)
- **`[RECOMMENDED]` devtmpfs support** → `CONFIG_DEVTMPFS=y`
- **`[RECOMMENDED]` Owner-mapped bind mounts** → unlocked via `CONFIG_USER_NS=y` (GKI 6.1 already has idmapped mounts; user namespaces enable `:owner` bind mounts in unprivileged containers)
- **`[OPTIONAL]` Sandboxing (user namespaces)** → `CONFIG_USER_NS=y`
- **`[OPTIONAL]` Macvlan support** → `CONFIG_MACVLAN=y`
- **`[OPTIONAL]` IPv6 NAT support** → `CONFIG_IP6_NF_NAT=y`, `CONFIG_IP6_NF_TARGET_MASQUERADE=y`
- **Bonus GKI-safe options included**: `CONFIG_NETFILTER_XT_MATCH_ADDRTYPE=y`, UFW/Fail2Ban netfilter & `IP_SET`, `CONFIG_TMPFS_POSIX_ACL=y`, `CONFIG_TMPFS_XATTR=y`.
- **Intentionally left OFF on GKI**: `CONFIG_CFS_BANDWIDTH` (CPU limit) and `CONFIG_CGROUP_PIDS` (process limit). Per Droidspaces docs, enabling either shifts core scheduler/cgroup structs (~4000 symbol CRCs) and bootloops GKI devices unless every `vendor_boot`/`vendor_dlkm`/`system_dlkm` module is rebuilt and flashed together.

## Quick Start (GitHub Actions)

1. Unzip and push the repository contents to GitHub.
2. Open **Actions** → **Build LineageOS 24+ SM8650 (caihong) Kernel** → **Run workflow**.
3. Keep defaults (`lineage-24.0`, `tiann/KernelSU` `main`, `thin` LTO) and start the run.
4. Download `AnyKernel3-caihong-lineage-24.0-...-KernelSU-Droidspaces-...zip` from **Releases** or **Artifacts**.

## Local Build (Ubuntu / Debian)

```bash
sudo apt-get install -y bc bison build-essential ccache cpio curl flex git \
  libelf-dev libssl-dev lz4 python3 tar unzip xz-utils zip zstd

chmod +x scripts/*.sh
LINEAGE_BRANCH=lineage-24.0 KSU_REF=main ./scripts/build.sh
./scripts/pack_anykernel.sh
```

## Flashing & Verification

1. **Back up `boot` first**:
   ```bash
   dd if=/dev/block/by-name/boot_$(getprop ro.boot.slot_suffix) of=/sdcard/boot_backup.img
   ```
2. Flash `AnyKernel3-caihong-*.zip` via **Kernel Flasher** / **Horizon Kernel Flasher** or custom recovery.
3. Reboot and verify:
   - **KernelSU Manager** shows **Working**.
   - **Droidspaces** → **Settings → Requirements → Check Requirements** passes all `[MUST HAVE]` and `[RECOMMENDED]` checks plus all ABI-safe `[OPTIONAL]` checks.
4. If the device bootloops due to a kABI padding slot conflict, restore `boot_backup.img` and rebuild with an alternative `kabi_patch` slot (`_1_2_3` or `_3_4_5`).
