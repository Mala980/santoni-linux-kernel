#!/usr/bin/env bash
# Local/CI build script for the Xiaomi Redmi 4X (santoni) mainline kernel.
# Usage: scripts/build-kernel.sh [workdir]
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORKDIR="${1:-$REPO_ROOT/work}"
KERNEL_REPO="${KERNEL_REPO:-msm89x7-mainline/linux}"
KERNEL_REF="${KERNEL_REF:-msm89x7/7.1.3}"
ROOT_UUID="${ROOT_UUID:-434467c7-bcbb-4ac9-bb6d-1e07e688d609}"

mkdir -p "$WORKDIR"
cd "$WORKDIR"

if [ ! -d linux/.git ]; then
  git init -q linux
  git -C linux remote add origin "https://github.com/${KERNEL_REPO}.git"
fi
git -C linux fetch --depth 1 origin "$KERNEL_REF"
git -C linux checkout -q FETCH_HEAD

shopt -s nullglob
for p in "$REPO_ROOT"/patches/*.patch; do
  echo ">>> applying patch: $p"
  git -C linux apply --verbose "$p"
done

cp "$REPO_ROOT/configs/pmos-qcom-msm89x7.config" linux/.config
(
  cd linux
  ./scripts/kconfig/merge_config.sh -m .config "$REPO_ROOT/configs/santoni.config"
  make ARCH=arm64 LLVM=1 olddefconfig
  make ARCH=arm64 LLVM=1 -j"$(nproc)" Image.gz dtbs modules
)

KREL="$(cat linux/include/config/kernel.release)"
OUT="$WORKDIR/out"
rm -rf "$OUT"
mkdir -p "$OUT/modules"
make -C linux ARCH=arm64 LLVM=1 INSTALL_MOD_PATH="$OUT/modules" INSTALL_MOD_STRIP=1 modules_install

DTB="arch/arm64/boot/dts/qcom/msm8940-xiaomi-santoni.dtb"
cp "linux/arch/arm64/boot/Image.gz" "$OUT/Image.gz"
cp "linux/$DTB" "$OUT/msm8940-xiaomi-santoni.dtb"
cp "linux/.config" "$OUT/config"
cp "linux/System.map" "$OUT/System.map"
cat "linux/arch/arm64/boot/Image.gz" "linux/$DTB" > "$OUT/Image.gz-dtb"
(cd "$OUT/modules" && tar -cJf "$OUT/modules-${KREL}.tar.xz" lib)

# Build Android boot image with the same geometry as the stock/reference santoni boot.img.
curl -fsSL -o "$OUT/mkbootimg.py" \
  https://raw.githubusercontent.com/aosp-mirror/platform_system_tools_mkbootimg/main/mkbootimg.py
CMDLINE="console=ttyMSM0,115200n8 earlycon=msm_hsl_uart,0x78B0000 androidboot.hardware=qcom androidboot.bootdevice=7824900.sdhci root=UUID=${ROOT_UUID} rootwait rw init=/sbin/init"
python3 "$OUT/mkbootimg.py" \
  --kernel "$OUT/Image.gz-dtb" \
  --cmdline "$CMDLINE" \
  --base 0x80000000 \
  --kernel_offset 0x00008000 \
  --ramdisk_offset 0x01000000 \
  --second_offset 0x00f00000 \
  --tags_offset 0x00000100 \
  --pagesize 4096 \
  --header_version 0 \
  --output "$OUT/boot.img"
rm -f "$OUT/mkbootimg.py"
echo ">>> built $OUT/boot.img (kernel $KREL)"
