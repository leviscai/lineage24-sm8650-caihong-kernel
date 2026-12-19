# LineageOS 24+ SM8650 (OnePlus Pad 2 / `caihong`) — KernelSU + Droidspaces

Современный минималистичный репозиторий для быстрой и стабильной сборки GKI 6.1 ядра **LineageOS 24+** (`LineageOS/android_kernel_oneplus_sm8650`) под **OnePlus Pad 2 (`caihong` / `oplus` `sm8650`)**.

## Структура проекта

```text
.
├── .github/workflows/
│   ├── build.yml                 # Основная сборка (ccache + ThinLTO cache + Step Summary + Release)
│   └── cleanup-cache.yml         # Очистка кешей ccache / ThinLTO в 1 клик
├── anykernel3/anykernel.sh       # Минимальный GKI 2.0 AnyKernel3 скрипт для caihong
├── config/
│   ├── droidspaces.conf          # Все ABI-безопасные опции Droidspaces для GKI 6.1
│   └── extras.conf               # Чистые kABI-безопасные опции (сеть, ФС, UASP, UHID/MGLRU, периферия)
└── scripts/
    ├── setup_toolchain.sh        # Загрузка и кеширование официального AOSP Clang (LLVM)
    ├── apply_droidspaces.sh      # Патч kABI padding + правка gki_defconfig на месте
    ├── apply_extras.sh           # Применение extras.conf + опциональный NTSync (root-only)
    ├── setup_ksu.sh              # Интеграция официального tiann/KernelSU
    ├── build.sh                  # Быстрая сборка с ccache, ThinLTO cache и fail-fast проверкой
    └── pack_anykernel.sh         # Упаковка AnyKernel3 .zip + .sha256
```

## Что включено

- **LineageOS 24+ (`lineage-24.0`)**: `android_kernel_oneplus_sm8650` + `sm8650-modules`, штатная цепочка `gki_defconfig` + `vendor/pineapple_GKI.config` + `vendor/oplus/pineapple_GKI.config`.
- **Официальный KernelSU (`tiann/KernelSU`)**: встроенный режим (`CONFIG_KSU=y` + kprobes) и удаление `android/abi_gki_protected_exports_*`.
- **Droidspaces (все ABI-безопасные опции GKI 6.1)**: `PID_NS`, `IPC_NS`, `SYSVIPC`, `POSIX_MQUEUE`, `DEVTMPFS`, `USER_NS` (включая owner-mapped bind mounts и unprivileged sandboxing), `MACVLAN`, `IPv6 NAT`, UFW/Fail2Ban + `IP_SET`, `TMPFS_XATTR`/`POSIX_ACL` + обязательный kABI-патч (`001.GKI-below-6.12-fix_sysvipc_kabi_6_7_8.patch`). `CONFIG_CFS_BANDWIDTH` и `CONFIG_CGROUP_PIDS` намеренно выключены и защищены fail-fast проверкой.
- **NTSync (только root)**: бэкпорт `/dev/ntsync` из `WildKernels/kernel_patches` (переключатель `enable_ntsync` в Actions).
- **Сеть**: `TCP BBRv1` + `FQ` по умолчанию, `CAKE` / `PIE` qdisc, `TTL` / `HL` Target, встроенный `WireGuard`.
- **Файловые системы и накопители**: `NTFS3` (LZX/XPRESS), `Btrfs`, `exFAT`, `SquashFS` (LZ4 + ZSTD для AppImage), сетевые `CIFS/SMB3` и `NFSv4`, `UASP` (`CONFIG_USB_UAS`) для быстрых USB-C SSD.
- **Ввод, память и периферия**: `UHID` + `UINPUT` (Sunshine/Moonlight, Wayland/Droidspaces), `MGLRU` (`CONFIG_LRU_GEN`), USB-Ethernet (`r8152`, `ax88179_178a`, `cdc_ether`, `rndis_host`), USB-Serial/UART (`cp210x`, `ch341`, `ftdi_sio`, `cdc_acm`) и геймпады (`xpad`, DualSense/Sony, Xbox, Nintendo).

## Ускорение сборки на GitHub Actions

- **Рекомендуется сделать репозиторий `Public`**: на бесплатном тарифе GitHub публичные репозитории получают раннер **4 vCPU / 16 ГБ ОЗУ** и безлимитные минуты (приватные — только 2 vCPU / 7 ГБ ОЗУ).
- **Кеширование**: кешируются AOSP Clang, `ccache` (с правильным `sloppiness` и фиксированным `KBUILD_BUILD_TIMESTAMP`) и `ThinLTO cache` (`ld.lld --thinlto-cache-dir`). Повторные сборки на 4 ядрах занимают ~8–15 минут.
- **Сброс кеша**: используйте workflow **Cleanup Build Caches** в 1 клик при крупных обновлениях ветки LineageOS.
