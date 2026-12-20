#!/usr/bin/env bash
# ==============================================================================
# Post-build KMI / vermagic / exact GKI STG CRC / BTF verification gate.
# Verifies compiled Image banner, vmlinux.symvers CRCs against stock
# android/abi_gki_aarch64.stg (fail-fast on ANY CRC drift), GKI KMI symbol list
# coverage, vmlinux .BTF section, and key kernel symbols.
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
WORK_DIR="${WORK_DIR:-$REPO_ROOT/work}"
KERNEL_DIR="$WORK_DIR/sm8650"
OUT_DIR="$KERNEL_DIR/out"

if [ -f "$WORK_DIR/build_meta.env" ]; then
  # shellcheck disable=SC1091
  source "$WORK_DIR/build_meta.env"
fi

IMAGE_PATH="${IMAGE_PATH:-$OUT_DIR/arch/arm64/boot/Image}"
KERNEL_RELEASE="${KERNEL_RELEASE:-$(cat "$OUT_DIR/include/config/kernel.release" 2>/dev/null || echo 'unknown')}"
ENABLE_NTSYNC="${ENABLE_NTSYNC:-1}"

if [ ! -f "$IMAGE_PATH" ]; then
  echo "[kmi] ERROR: Kernel Image not found at $IMAGE_PATH" >&2
  exit 1
fi

echo "[kmi] Running post-build KMI, exact GKI CRC, vermagic & BTF verification..."

python3 - "$IMAGE_PATH" "$OUT_DIR" "$KERNEL_DIR" "$KERNEL_RELEASE" "$ENABLE_NTSYNC" "$WORK_DIR" <<'PYEOF'
import glob
import os
import re
import shutil
import subprocess
import sys

image_path, out_dir, kernel_dir, kernel_release, enable_ntsync, work_dir = sys.argv[1:7]

status = "PASS"
warnings = []
failures = []
rows = []

# 1. Inspect embedded Linux version banner in Image
with open(image_path, "rb") as f:
    img_bytes = f.read()

m = re.search(rb"Linux version ([^\x00\r\n]+)", img_bytes)
banner = m.group(0).decode("utf-8", errors="replace") if m else ""

if not banner:
    failures.append("Linux version banner not found inside compiled Image")
    rows.append(("Image banner", "❌ NOT FOUND"))
else:
    if kernel_release in banner:
        rows.append(("Image banner", f"✅ matches `{kernel_release}`"))
    else:
        failures.append(f"Image banner does not contain expected release '{kernel_release}': {banner}")
        rows.append(("Image banner", f"❌ mismatch (`{banner[:80]}`)"))

vermagic_clean = "-dirty" not in kernel_release and "-dirty" not in banner
if vermagic_clean:
    rows.append(("Clean vermagic", "✅ no `-dirty` suffix"))
else:
    failures.append(f"Dirty suffix detected in kernel release/banner: {kernel_release}")
    rows.append(("Clean vermagic", "❌ `-dirty` detected"))

# 2. Check vmlinux.symvers / Module.symvers & CRC sanity
symvers_path = None
for candidate in (
    os.path.join(out_dir, "Module.symvers"),
    os.path.join(out_dir, "vmlinux.symvers"),
):
    if os.path.isfile(candidate) and os.path.getsize(candidate) > 0:
        symvers_path = candidate
        break

exported = {}
zero_crc_count = 0
if symvers_path:
    with open(symvers_path, "r", encoding="utf-8", errors="replace") as f:
        for line in f:
            parts = line.strip().split()
            if len(parts) >= 2:
                crc_raw, sym = parts[0], parts[1]
                try:
                    crc_int = int(crc_raw, 16)
                except ValueError:
                    crc_int = 0
                exported[sym] = crc_int
                if crc_int == 0:
                    zero_crc_count += 1
    rows.append(("Exported symbols", f"✅ `{len(exported)}` (`{os.path.basename(symvers_path)}`)"))
    if zero_crc_count > 0:
        warnings.append(f"{zero_crc_count} exported symbols have zero CRC")
        rows.append(("MODVERSIONS CRCs", f"⚠️ {zero_crc_count} zero-CRC symbols"))
    else:
        rows.append(("MODVERSIONS CRCs", "✅ all non-zero"))
else:
    failures.append("Neither Module.symvers nor vmlinux.symvers found; cannot verify GKI kABI CRCs")
    rows.append(("Exported symbols", "❌ symvers file missing"))

# 3. Exact GKI kABI CRC comparison against android/abi_gki_aarch64.stg (fail-fast on ANY CRC drift!)
stg_path = os.path.join(kernel_dir, "android", "abi_gki_aarch64.stg")
crc_mismatches = []
stg_checked = 0
if os.path.isfile(stg_path) and exported:
    in_sym = False
    cur_name = None
    cur_crc = None
    cur_defined = False
    stg_crcs = {}
    with open(stg_path, "r", encoding="utf-8", errors="replace") as f:
        for line in f:
            s = line.strip()
            if s.startswith("elf_symbol {"):
                in_sym = True
                cur_name = None
                cur_crc = None
                cur_defined = False
            elif in_sym:
                if s == "}":
                    if cur_defined and cur_name and cur_crc is not None:
                        stg_crcs[cur_name] = cur_crc
                    in_sym = False
                elif s.startswith('name: "'):
                    cur_name = s[7:-1]
                elif s == "is_defined: true":
                    cur_defined = True
                elif s.startswith("crc: 0x"):
                    try:
                        cur_crc = int(s.split("crc:")[1].strip(), 16)
                    except ValueError:
                        cur_crc = None

    for sym, exp_crc in stg_crcs.items():
        if sym in exported:
            stg_checked += 1
            if exported[sym] != exp_crc:
                crc_mismatches.append((sym, exp_crc, exported[sym]))

    if stg_checked > 0:
        if not crc_mismatches:
            rows.append(("GKI STG exact CRC match", f"✅ `{stg_checked}/{stg_checked}` symbols identical (0 kABI drift)"))
        else:
            sample = ", ".join(f"{s} (0x{e:08x}!=0x{g:08x})" for s, e, g in crc_mismatches[:10])
            failures.append(f"kABI CRC BREAK! {len(crc_mismatches)}/{stg_checked} GKI symbols changed CRC: {sample}")
            rows.append(("GKI STG exact CRC match", f"❌ `{len(crc_mismatches)}/{stg_checked}` CRC mismatches (kABI BROKEN!)"))
    else:
        rows.append(("GKI STG exact CRC match", "ℹ️ skipped (no overlapping STG symbols)"))
elif not os.path.isfile(stg_path):
    rows.append(("GKI STG exact CRC match", "ℹ️ skipped (abi_gki_aarch64.stg not found)"))
else:
    rows.append(("GKI STG exact CRC match", "❌ skipped (no exported symvers)"))

# 4. Check GKI KMI symbol list coverage if present in kernel tree
kmi_lists = sorted(
    p for p in glob.glob(os.path.join(kernel_dir, "android", "abi_gki_aarch64*"))
    if os.path.isfile(p) and not p.endswith((".xml", ".stg", ".md"))
)
if kmi_lists and exported:
    required_kmi = set()
    for p in kmi_lists:
        with open(p, "r", encoding="utf-8", errors="replace") as f:
            for line in f:
                s = line.strip()
                if not s or s.startswith("[") or s.startswith("#"):
                    continue
                required_kmi.add(s.split()[0])
    if required_kmi:
        missing = sorted(required_kmi - set(exported.keys()))
        covered = len(required_kmi) - len(missing)
        if not missing:
            rows.append(("GKI KMI symbol list", f"✅ `{covered}/{len(required_kmi)}` present"))
        else:
            pct = (covered / len(required_kmi)) * 100.0
            rows.append(("GKI KMI symbol list", f"ℹ️ `{covered}/{len(required_kmi)}` in vmlinux ({pct:.1f}%; rest in system_dlkm)"))
else:
    rows.append(("GKI KMI symbol list", "ℹ️ skipped (no symbol list or symvers)"))

# 5. Verify key symbols in System.map (KernelSU + optional NTSync)
sysmap_path = os.path.join(out_dir, "System.map")
if os.path.isfile(sysmap_path):
    with open(sysmap_path, "r", encoding="utf-8", errors="replace") as f:
        sysmap_text = f.read()
    has_ksu = bool(re.search(r"\b(kernelsu_init|ksu_.*init|ksu_handle_)\w*\b", sysmap_text))
    if has_ksu:
        rows.append(("KernelSU symbols", "✅ present in `System.map`"))
    else:
        failures.append("No KernelSU symbols found in System.map")
        rows.append(("KernelSU symbols", "❌ NOT FOUND"))

    if enable_ntsync in ("1", "true", "True"):
        has_ntsync = bool(re.search(r"\bntsync_\w+\b", sysmap_text))
        if has_ntsync:
            rows.append(("NTSync symbols", "✅ present in `System.map`"))
        else:
            failures.append("NTSync enabled but no ntsync_* symbols found in System.map")
            rows.append(("NTSync symbols", "❌ NOT FOUND"))

# 6. Verify .BTF section inside vmlinux when CONFIG_DEBUG_INFO_BTF=y
btf_present = False
cfg_path = os.path.join(out_dir, ".config")
vmlinux_path = os.path.join(out_dir, "vmlinux")
btf_enabled = False
if os.path.isfile(cfg_path):
    with open(cfg_path, "r", encoding="utf-8", errors="replace") as f:
        btf_enabled = any(line.strip() == "CONFIG_DEBUG_INFO_BTF=y" for line in f)

readelf_bin = shutil.which("llvm-readelf") or shutil.which("readelf")
if btf_enabled and os.path.isfile(vmlinux_path) and readelf_bin:
    proc = subprocess.run([readelf_bin, "-S", vmlinux_path], capture_output=True, text=True)
    if proc.returncode == 0 and ".BTF" in proc.stdout:
        btf_present = True
        rows.append(("vmlinux `.BTF` section", "✅ present"))
    else:
        failures.append("CONFIG_DEBUG_INFO_BTF=y is set, but .BTF section is missing in vmlinux")
        rows.append(("vmlinux `.BTF` section", "❌ MISSING"))
elif btf_enabled:
    warnings.append("Could not inspect .BTF section (vmlinux or readelf unavailable)")
    rows.append(("vmlinux `.BTF` section", "⚠️ skipped"))

# 7. Record config.diff summary
diff_path = os.path.join(work_dir, "config.diff")
if os.path.isfile(diff_path):
    with open(diff_path, "r", encoding="utf-8", errors="replace") as f:
        diff_lines = [l for l in f if l.strip()]
    rows.append(("`diffconfig` vs stock", f"✅ `{len(diff_lines)}` option changes (`config.diff`)"))

if failures:
    status = "FAIL"
elif warnings:
    status = "WARN"

report_path = os.path.join(work_dir, "kmi_report.md")
with open(report_path, "w", encoding="utf-8") as f:
    f.write("| Check | Result |\n")
    f.write("| --- | --- |\n")
    for k, v in rows:
        f.write(f"| {k} | {v} |\n")
    if crc_mismatches:
        f.write("\n### ❌ Broken GKI Symbol CRCs (first 25)\n\n")
        f.write("| Symbol | Expected (Stock STG) | Compiled (`vmlinux.symvers`) |\n")
        f.write("| --- | --- | --- |\n")
        for s, e, g in crc_mismatches[:25]:
            f.write(f"| `{s}` | `0x{e:08x}` | `0x{g:08x}` |\n")
    if banner:
        f.write(f"\n> **Compiled Banner:** `{banner}`\n")

meta_path = os.path.join(work_dir, "build_meta.env")
safe_banner = banner.replace('"', '\\"').replace("$", "\\$").replace("`", "")
with open(meta_path, "a", encoding="utf-8") as f:
    f.write(f'KMI_CHECK_STATUS="{status}"\n')
    f.write(f'KMI_EXPORTED_SYMBOLS="{len(exported)}"\n')
    f.write(f'KMI_STG_CHECKED="{stg_checked}"\n')
    f.write(f'KMI_CRC_MISMATCHES="{len(crc_mismatches)}"\n')
    f.write(f'KMI_VERMAGIC_CLEAN="{str(vermagic_clean).lower()}"\n')
    f.write(f'KMI_BTF_PRESENT="{str(btf_present).lower()}"\n')
    f.write(f'KERNEL_BANNER="{safe_banner}"\n')

print(f"[kmi] Status: {status} | Exported: {len(exported)} | STG CRC checked: {stg_checked} | Mismatches: {len(crc_mismatches)} | BTF: {btf_present}")
for k, v in rows:
    print(f"  - {k}: {v}")
for w in warnings:
    print(f"[kmi] WARN: {w}")
for err in failures:
    print(f"[kmi] FAIL: {err}", file=sys.stderr)

if failures:
    sys.exit(1)
PYEOF
