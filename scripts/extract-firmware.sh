#!/usr/bin/env bash
# Build an OpenWrt /lib/firmware overlay from a santoni hardware dump.
# Inputs (from the Android device): firmware.tar.gz (vendor firmware_mnt/image),
# /system/etc/firmware/wlan/prima/WCNSS_cfg.dat and /data/vendor/wifi configs.
set -euo pipefail
SRC="${1:?usage: extract-firmware.sh <hw-dump-dir> <out-dir>}"
OUT="${2:?usage: extract-firmware.sh <hw-dump-dir> <out-dir>}"

mkdir -p "$OUT/image"
tar -xzf "$SRC/tar/firmware.tar.gz" -C "$OUT/image" --strip-components=2
if [ -f "$SRC/WCNSS_qcom_cfg.ini" ]; then
  mkdir -p "$OUT/wlan/prima"
  cp "$SRC/WCNSS_qcom_cfg.ini" "$OUT/wlan/prima/WCNSS_qcom_cfg.ini"
fi
if [ -d "$SRC/system_etc_firmware" ]; then
  cp -a "$SRC/system_etc_firmware/wlan" "$OUT/" 2>/dev/null || true
fi
echo "Firmware extracted to $OUT (copy contents into OpenWrt /lib/firmware)"
