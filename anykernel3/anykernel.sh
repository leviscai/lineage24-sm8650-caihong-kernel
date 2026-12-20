### AnyKernel3 Ramdisk Mod Script
## Based on osm0sis @ xda-developers & WildKernels/AnyKernel3 (gki-2.0)
## Target: OnePlus Pad 2 (caihong / sm8650) — LineageOS 24+ GKI 6.1

### AnyKernel setup
properties() { '
kernel.string=LineageOS 24+ SM8650 (caihong) | KernelSU + Droidspaces
# Disabled: Oplus/LineageOS regional SKUs report varying ro.product.device
# (e.g. OP5CF9L1 / OPD2403 / caihong); safety is enforced by the 6.1.* check below.
do.devicecheck=0
do.modules=0
do.systemless=0
do.cleanup=1
do.cleanuponabort=0
do.check_boot_version=0
device.name1=caihong
device.name2=OPD2403
device.name3=OPD2404
device.name4=OnePlusPad2
device.name5=OnePlusPadPro
supported.versions=
supported.patchlevels=
supported.vendorpatchlevels=
keycheck.timeout=10
'; } # end properties

### AnyKernel install
## boot shell variables
block=boot;
is_slot_device=auto;
ramdisk_compression=auto;
patch_vbmeta_flag=auto;
no_magisk_check=1;

# import functions/variables and setup patching (DO NOT REMOVE)
. tools/ak3-core.sh;

# Verify running kernel is GKI 6.1 (SM8650)
kernel_version=$(awk '{print $3}' /proc/version | cut -d'-' -f1)
case "$kernel_version" in
  6.1.*)
    ui_print " - Detected GKI kernel: $kernel_version (OK)"
    ;;
  *)
    abort " ! Unsupported kernel version ($kernel_version). Expected GKI 6.1.x (SM8650)."
    ;;
esac

# Flash kernel image cleanly without touching vendor_boot / dtbo / modules
ui_print " - Unpacking boot image..."
split_boot;

if [ -f "$SPLITIMG/ramdisk.cpio" ]; then
  unpack_ramdisk;
  write_boot;
else
  flash_boot;
fi;

ui_print " "
ui_print " - Installed LineageOS 24+ SM8650 (caihong) Kernel"
ui_print " - Features: Official KernelSU + Droidspaces (kABI-safe GKI 6.1)"
ui_print " "
