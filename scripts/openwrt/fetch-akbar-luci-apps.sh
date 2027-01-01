#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
#
# Fetch the pinned akbar-npj LuCI/reference packages into an external OpenWrt
# ImageBuilder FILES overlay directory.
#
# The fetched packages are third-party works and are intentionally NOT stored
# in this GPL-2.0-only repository. In particular, luci-app-sms-manager is
# GPL-3.0 (Rafał Wabik / IceG, eko.one.pl forum); the generated overlay must
# stay outside the repository and any GPL-2.0-only release artifact.
#
# Usage: fetch-akbar-luci-apps.sh /path/outside/repo/openwrt-files
#
# This script only stages the upstream reference packages. The Santoni-specific
# adaptations live in the local external overlay (not in this repository) and
# are described in docs/OPENWRT-SANTONI.md ("Third-party LuCI apps").

set -eu

COMMIT="a94225b82efb1d83099da10476584233499cee20"
TARBALL_SHA256="952c4e513fc664be5b78a7f23a04cb53de8c6db51eb9979b2463ca557716ffa9"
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
printf '%s  %s\n' "$TARBALL_SHA256" "$TMP/src.tar.gz" | sha256sum -c - >/dev/null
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

# ---------------------------------------------------------------------------
# Existing LuCI apps used on santoni
# ---------------------------------------------------------------------------

# luci-app-sms-manager 1.1.4 (GPL-3.0, Rafał Wabik / IceG)
copy_luci "$SRC/luci-app-sms-manager"
# Santoni uses a preseeded /etc/config/sms_manager and leaves the service
# disabled; the upstream uci-defaults scripts are not installed.
rm -f "$DEST/etc/uci-defaults/setup_sms_manager.sh" \
	"$DEST/etc/uci-defaults/off_sms_manager.sh"

# luci-app-usb-gadget 1.0 (GPL-2.0, Miguel Fuertes) and
# uci-usb-gadget 1.0.0 (GPL-2.0-only, Miguel Fuertes)
copy_luci "$SRC/luci-app-usb-gadget"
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

# luci-app-clients 1.0 (GPL-2.0, akbar-npj) -- unchanged on santoni.
copy_luci "$SRC/luci-app-clients"

# ---------------------------------------------------------------------------
# Adapted LuCI apps (upstream reference only; Santoni replacements live in the
# local external overlay and are documented in docs/OPENWRT-SANTONI.md)
# ---------------------------------------------------------------------------

# luci-app-battery 1.0 (GPL-2.0-only): the upstream Lua page and PM8916
# board-profile charge-limit/LED monitors do not match santoni's qcom-battery /
# qcom-smbchg-usb supply names or lack charge_enabled.  The Santoni overlay
# replaces the page with a JS view and adds battery-ctl / battery-settings;
# exclude the conflicting upstream Lua and monitor files.
copy_luci "$SRC/luci-app-battery"
rm -rf "$DEST/usr/lib/lua/luci/controller/battery.lua" \
	"$DEST/usr/lib/lua/luci/view/battery" \
	"$DEST/etc/init.d/battery-charge-limit" \
	"$DEST/etc/init.d/battery-led-monitor" \
	"$DEST/usr/sbin/battery-charge-limit" \
	"$DEST/usr/sbin/battery-led-monitor" \
	"$DEST/usr/sbin/battery-session"

# luci-app-led-setup 1.0 (GPL-2.0-only, akbar-npj) plus the selected LED
# reference files from msm89xx-scripts 1.0 (GPL-2.0-only, akbar-npj).
# Santoni replaces the separated wifi/modem/battery monitors with one unified
# santoni-led-monitor, and adapts leds.sh / led-probe / etc/config/leds in the
# local external overlay.  The hidden native LED menu override is not used.
copy_luci "$SRC/luci-app-led-setup"
rm -f "$DEST/usr/share/luci/menu.d/luci-zz-led-config-hidden.json"
mkdir -p "$DEST/usr/share/msm89xx" "$DEST/usr/sbin" "$DEST/etc/config"
cp "$SRC/msm89xx-scripts/root/usr/share/msm89xx/leds.sh" \
	"$DEST/usr/share/msm89xx/leds.sh"
cp "$SRC/msm89xx-scripts/root/usr/sbin/led-probe" "$DEST/usr/sbin/led-probe"
cp "$SRC/msm89xx-scripts/root/etc/config/leds" "$DEST/etc/config/leds"
chmod 755 "$DEST/usr/sbin/led-probe"

# luci-app-update-notify 1.0 (GPL-2.0-only, akbar-npj).  Santoni has no
# firmware-upgrade tool: the local overlay strips the firmware/hotfix JS
# includes and ACL paths and keeps the package-update dashboard notice only.
copy_luci "$SRC/luci-app-update-notify"
rm -f "$DEST/www/luci-static/resources/view/status/include/99_firmware-upgrade-notice.js" \
	"$DEST/www/luci-static/resources/view/status/include/99_hotfix-notice.js"

# luci-app-modem-watchdog 1.0 (GPL-2.0, giraygokirmak).  Santoni ports the
# config page to the minimal wwan/qmapmux0.0 watchdog and adds the
# /etc/config/modem-watchdog + init/daemon files in the local external overlay.
copy_luci "$SRC/luci-app-modem-watchdog"

# luci-app-ufi-voice 1.0 (GPL-2.0) plus the upstream ufivoice.config reference.
# The full ufi-voice user-space stack (C daemons, Asterisk, ALSA, Python,
# IMS/EFS helpers) is intentionally NOT fetched or installed on santoni; the
# local overlay provides only the configuration page, wan_iface='wwan' config
# and a read-only secret-safe status helper.
copy_luci "$SRC/luci-app-ufi-voice"
mkdir -p "$DEST/etc/config"
cp "$SRC/ufi-voice/files/ufivoice.config" "$DEST/etc/config/ufivoice"

# ---------------------------------------------------------------------------
# Explicitly excluded upstream packages (not staged)
# ---------------------------------------------------------------------------
# - luci-app-wifi-sta + msm89xx-scripts wifi-sta-* helpers: wcn36xx-specific
#   `iw` late-STA hooks and restart-firmware assumptions do not apply to the
#   santoni wcn36xx AP setup.
# - ufi-voice (full daemon/Asterisk/IMS stack), ufi-voice-asterisk, diag-efs,
#   diag-logtool, dongie-ims: require alsa-lib/alsa-utils/python3/asterisk and
#   the unmerged msm89xx/patches/873 voice kernel patch; not built for 7.3.11.
# - msm89xx-firmware-upgrade, luci-app-firmware-upgrade, reboot-edl: santoni
#   keeps the SD-card rootfs and boot partition workflow in this repository.
# - msm89xx-scripts services other than the selected LED reference files
#   (tailscale, sqm-cake, clat, uplink, voip-qos, wifi-sta, time-sync,
#   modemmanager-proto-hotfix): board/package specific and superseded by the
#   native netifd modemmanager protocol + santoni-cellular.
# - luci-app-cpu-perf, luci-app-cups, cups, ghostscript, luci-app-lcd-dashboard,
#   lcd-dashboard, luci-theme-feelgood, amneziawg/km1590/qrtr/qmi-raw/rmtfs/
#   ats-probe/bt-spp/bt-ssp-guard/qcom-carrier-autocfg/qcom-time-daemon:
#   unrelated or already handled by the custom kernel/rootfs.

cat <<EOF
>>> staged upstream reference in $DEST
    source: https://github.com/$REPO @ $COMMIT
    tarball sha256: $TARBALL_SHA256
    staged packages (all treated as third-party external overlay):
      luci-app-sms-manager 1.1.4 (GPL-3.0, Rafał Wabik / IceG,
        eko.one.pl forum)
      luci-app-usb-gadget 1.0 (GPL-2.0, Miguel Fuertes)
      uci-usb-gadget 1.0.0 (GPL-2.0-only, Miguel Fuertes)
      luci-app-clients 1.0 (GPL-2.0, akbar-npj)
      luci-app-battery 1.0 (GPL-2.0-only; upstream Lua / PM8916 monitors
        excluded)
      luci-app-led-setup 1.0 (GPL-2.0-only, akbar-npj) + msm89xx-scripts
        LED reference files: leds.sh, led-probe, etc/config/leds
        (GPL-2.0-only, akbar-npj)
      luci-app-update-notify 1.0 (GPL-2.0-only, akbar-npj; firmware/hotfix
        includes excluded)
      luci-app-modem-watchdog 1.0 (GPL-2.0, giraygokirmak)
      luci-app-ufi-voice 1.0 (GPL-2.0) + ufivoice.config reference only
    excluded: full ufi-voice/Asterisk/IMS stack, luci-app-wifi-sta,
      firmware-upgrade/reboot-edl, rest of msm89xx-scripts, and unrelated apps
      listed in the script comments.
    Apply the Santoni adaptations from the local external overlay (not stored
    in this repository) before building; see docs/OPENWRT-SANTONI.md
    ("Third-party LuCI apps").
EOF
