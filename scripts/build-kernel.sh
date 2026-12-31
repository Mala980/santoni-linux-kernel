#!/usr/bin/env bash
# Local/CI build script for the Xiaomi Redmi 4X (santoni) mainline kernel.
# Fetches the official kernel.org release tarball and applies patches/*.patch.
# Usage: scripts/build-kernel.sh [workdir]
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORKDIR="${1:-$REPO_ROOT/work}"
KERNEL_VERSION="${KERNEL_VERSION:-7.3.11}"
KERNEL_SERIES="${KERNEL_VERSION%%.*}.x"
KERNEL_URL="${KERNEL_URL:-https://cdn.kernel.org/pub/linux/kernel/v${KERNEL_SERIES}/linux-${KERNEL_VERSION}.tar.xz}"
KERNEL_TARBALL="$WORKDIR/linux-${KERNEL_VERSION}.tar.xz"
ROOT_DEV="${ROOT_DEV:-/dev/mmcblk1p2}"

mkdir -p "$WORKDIR"
cd "$WORKDIR"

if [ ! -s "$KERNEL_TARBALL" ]; then
  echo ">>> downloading $KERNEL_URL"
  curl -fSL --retry 3 -o "$KERNEL_TARBALL.part" "$KERNEL_URL"
  mv "$KERNEL_TARBALL.part" "$KERNEL_TARBALL"
fi

rm -rf linux
mkdir -p linux
echo ">>> extracting Linux $KERNEL_VERSION"
tar -xJf "$KERNEL_TARBALL" -C linux --strip-components=1
# Make git apply treat linux/ as the repository root even when WORKDIR is inside
# a parent git checkout (e.g. GITHUB_WORKSPACE/work on CI).
git -C linux init -q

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

# OpenWrt's kmodloader only scans /lib/modules/<release>/*.ko (it does not
# recurse into kernel/), so expose every module with a top-level symlink just
# like OpenWrt's own kernel module packaging does.
MODBASE="$OUT/modules/lib/modules/$KREL"
echo ">>> flattening module links under $MODBASE"
while IFS= read -r ko; do
  rel="${ko#"$MODBASE"/}"
  ln -sf "$rel" "$MODBASE/$(basename "$ko")"
done < <(find "$MODBASE/kernel" -type f -name '*.ko' | sort)

DTB="arch/arm64/boot/dts/qcom/msm8940-xiaomi-santoni.dtb"
cp "linux/arch/arm64/boot/Image.gz" "$OUT/Image.gz"
cp "linux/$DTB" "$OUT/msm8940-xiaomi-santoni.dtb"
cp "linux/.config" "$OUT/config"
cp "linux/System.map" "$OUT/System.map"
cat "linux/arch/arm64/boot/Image.gz" "linux/$DTB" > "$OUT/Image.gz-dtb"
(cd "$OUT/modules" && tar -cJf "$OUT/modules-${KREL}.tar.xz" lib)

# Build Android boot image with the same geometry as the stock/reference santoni boot.img.
# The mainline kernel cannot resolve root=UUID= without an initramfs; on santoni
# the SD card is mmcblk1 (eMMC is mmcblk0).
CMDLINE="console=ttyMSM0,115200n8 console=tty0 earlycon=msm_serial_dm,0x78b0000 androidboot.hardware=qcom androidboot.bootdevice=7824900.sdhci root=${ROOT_DEV} rootfstype=ext4 rootwait rw init=/sbin/init"
python3 "$REPO_ROOT/scripts/mkbootimg.py" \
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
echo ">>> built $OUT/boot.img (kernel $KREL)"
