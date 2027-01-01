#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
#
# Fetch the pinned akbar-npj LuCI reference packages into an external
# OpenWrt ImageBuilder FILES overlay directory.
#
# The fetched packages are third-party works and are intentionally NOT stored
# in this GPL-2.0-only repository. In particular, luci-app-sms-manager is
# GPL-3.0 (Rafal Wabik / IceG, eko.one.pl forum); the generated overlay must
# stay outside the repository and any GPL-2.0-only release artifact.
#
# Usage: fetch-akbar-luci-apps.sh /path/outside/repo/openwrt-files
#
# This script only stages the upstream reference. The Santoni-specific
# patches applied to the local overlay are described in
# docs/OPENWRT-SANTONI.md ("Third-party LuCI apps").

set -eu

COMMIT="a94225b82efb1d83099da10476584233499cee20"
REPO="akbar-npj/msm8916-openwrt"

DEST="${1:-}"
if [ -z "$DEST" ]; then
	echo "usage: $0 /path/outside/repo/openwrt-files" >&2
	exit 2
fi

case "$DEST" in
	/*) ;;
	*) DEST="$(pwd)/$DEST" ;;
esac

REPO_ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
mkdir -p "$DEST"
DEST=$(CDPATH= cd -- "$DEST" && pwd)

case "$DEST" in
	"$REPO_ROOT"|"$REPO_ROOT"/*)
		echo "refusing to write third-party overlay inside $REPO_ROOT" >&2
		echo "choose a directory outside the public repository" >&2
		exit 1
		;;
esac

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT INT TERM

echo ">>> fetching $REPO@$COMMIT"
curl -fsSL "https://codeload.github.com/$REPO/tar.gz/$COMMIT" -o "$TMP/src.tar.gz"
tar -xzf "$TMP/src.tar.gz" -C "$TMP"
SRC="$TMP/msm8916-openwrt-$COMMIT/packages"

copy_luci() {
	src="$1"
	[ -d "$src/root" ] && cp -a "$src/root/." "$DEST/"
	if [ -d "$src/htdocs" ]; then
		mkdir -p "$DEST/www"
		cp -a "$src/htdocs/." "$DEST/www/"
	fi
}

copy_luci "$SRC/luci-app-sms-manager"
copy_luci "$SRC/luci-app-usb-gadget"
copy_luci "$SRC/luci-app-clients"

mkdir -p "$DEST/etc/config" "$DEST/etc/init.d" "$DEST/etc/hotplug.d/net" \
	"$DEST/usr/sbin" "$DEST/etc/rc.d"
cp "$SRC/uci-usb-gadget/files/usbgadget.config" "$DEST/etc/config/usbgadget"
cp "$SRC/uci-usb-gadget/files/usb-gadget.init" "$DEST/etc/init.d/usb-gadget"
cp "$SRC/uci-usb-gadget/files/usb-gadget-probe.init" "$DEST/etc/init.d/usb-gadget-probe"
cp "$SRC/uci-usb-gadget/files/usb-gadget.sh" "$DEST/usr/sbin/usb-gadget"
cp "$SRC/uci-usb-gadget/files/usb-gadget-probe" "$DEST/usr/sbin/usb-gadget-probe"
cp "$SRC/uci-usb-gadget/files/30-usb-gadget-bridge" \
	"$DEST/etc/hotplug.d/net/30-usb-gadget-bridge"

chmod 755 "$DEST/etc/init.d/usb-gadget" "$DEST/etc/init.d/usb-gadget-probe" \
	"$DEST/usr/sbin/usb-gadget" "$DEST/usr/sbin/usb-gadget-probe"
ln -sfn ../init.d/usb-gadget "$DEST/etc/rc.d/S99usb-gadget"
ln -sfn ../init.d/usb-gadget-probe "$DEST/etc/rc.d/S99usb-gadget-probe"

# Santoni uses a preseeded /etc/config/sms_manager and leaves the service
# disabled; the upstream uci-defaults scripts are not installed.
rm -f "$DEST/etc/uci-defaults/setup_sms_manager.sh" \
	"$DEST/etc/uci-defaults/off_sms_manager.sh"

cat <<EOF
>>> staged upstream reference in $DEST
    source: https://github.com/$REPO @ $COMMIT
    packages: luci-app-sms-manager (GPL-3.0, Rafał Wabik / IceG,
              eko.one.pl forum), luci-app-usb-gadget (GPL-2.0),
              uci-usb-gadget (GPL-2.0), luci-app-clients (GPL-2.0)
    Keep this directory outside the public repository and apply the Santoni
    overlay changes documented in docs/OPENWRT-SANTONI.md before building.
EOF
