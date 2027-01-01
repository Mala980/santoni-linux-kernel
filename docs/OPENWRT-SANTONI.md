# OpenWrt on Xiaomi Redmi 4X (santoni)

This document records the working OpenWrt/SD-card setup for the mainline
Linux `7.3.11-chewy` kernel built by this repository. The root filesystem is
the latest stable official **OpenWrt 25.12.7** (`r33553-be3d18fc70`) for
`armsr/armv8`, profile `generic`, architecture `aarch64_generic`, using
`apk` and `firewall4`/nftables. It covers deployment, module loading, WiFi AP,
native ModemManager/netifd cellular data, patched netifd/protocol notes,
adapted third-party LuCI apps, firewall/NTP persistence, verified hardware
status, LTE/CA findings, and known limitations.

## 1. SD-card layout and boot

The reference layout is a 4 GB SD card with two ext4 partitions:

- `p1` (60 MB): boot/helper files and logs (`/mnt/mmcblk1p1`).
- `p2` (rest of card): OpenWrt rootfs (`/`), mounted from `/dev/mmcblk1p2`.

The internal eMMC is `mmcblk0`; Android data is left untouched. Flash the kernel
built by CI to the phone boot partition (`/dev/mmcblk0p21` on this device):

```bash
fastboot flash boot boot.img
```

The generated `boot.img` uses the Android boot v0 geometry required by the
santoni bootloader (4096-byte pages, base `0x80000000`) and the command line:

```
console=ttyMSM0,115200n8 console=tty0 earlycon=msm_serial_dm,0x78b0000 \
androidboot.hardware=qcom androidboot.bootdevice=7824900.sdhci \
root=/dev/mmcblk1p2 rootfstype=ext4 rootwait rw init=/sbin/init
```

## 2. Official OpenWrt 25.12.7 rootfs build and deployment

Use the official OpenWrt 25.12.7 ImageBuilder for `armsr/armv8`:

```text
openwrt-imagebuilder-25.12.7-armsr-armv8.Linux-x86_64.tar.zst
```

The verified package set includes:

```text
modemmanager qmi-utils curl wpad-basic-mbedtls wifi-scripts \
iw wireless-regdb dbus glib2 libqrtr-glib \
luci luci-ssl luci-app-firewall luci-proto-modemmanager
```

The explicit extra-package list is kept in
`scripts/openwrt/openwrt-packages.txt`. The clean ImageBuilder rootfs has 221
installed packages. LuCI is served by `uhttpd` over HTTPS (`luci-ssl`), with
`rpcd`/`uhttpd-mod-ubus` providing the RPC backend. Both HTTP and HTTPS
listeners and root login were verified.

`network.wwan` uses the official 25.12.7 **native netifd `modemmanager`
protocol** (`luci-proto-modemmanager` provides the LuCI page). netifd owns the
bearer IPv4 address, default route, DNS and `fw4` interface membership; the
`santoni-cellular` service is only a supervisor for configuration validation,
modem-online recovery, clock sync and firewall self-heal (see section 4).

Two external-overlay pieces make this work on santoni's dotted QMAP netdev:

- `sbin/netifd` — patched OpenWrt netifd (built from
  `netifd-2027.01.01~1393b590`, branch `santoni-fix`, commit
  `1393b59012e21b335e7ea0a2938c3abb220feec2`). An existing kernel netdev whose
  name contains a dot (`qmapmux0.0`) and which has no `DEVTYPE=vlan` is treated
  as a simple device instead of a VLAN/alias requiring rename, avoiding
  rename/`InvalidArgs` hotplug failures.
- `lib/netifd/proto/modemmanager.sh` — official 25.12.7 protocol kept with four
  minimal fixes: skip `proto_send_update` when PLMN is empty (automatic/home
  registration), tolerate initial EPS-bearer set failure (warn and continue),
  return a transient connect failure for netifd retry instead of
  `proto_block_restart`, and default `disable_modem` to `0`.

### Third-party LuCI apps and external overlay

The selected third-party apps from the `akbar-npj` reference
(`akbar-npj/msm8916-openwrt`, pinned commit
`a94225b82efb1d83099da10476584233499cee20`) are integrated as a
build-time-fetched external `FILES` overlay, not copied into this
GPL-2.0-only repository. Santoni adaptations and configs also live in that
external overlay (outside the repository) and are overlaid after the upstream
fetch.

`scripts/openwrt/fetch-akbar-luci-apps.sh` fetches the pinned tree (verified
against tarball sha256
`952c4e513fc664be5b78a7f23a04cb53de8c6db51eb9979b2463ca557716ffa9`) and stages
the selected upstream reference packages with attribution and explicit
exclusions. It stages:

- `luci-app-sms-manager` 1.1.4 (GPL-3.0, Rafał Wabik / IceG, eko.one.pl
  forum) — SMS, USSD, AT and configuration pages plus a ModemManager status
  widget. The service is preconfigured disabled with a mode `0600`
  `/etc/config/sms_manager`, prefix `+62`, all modem selectors pointed at
  `Modem/0`, and LED notifications off.
- `luci-app-usb-gadget` 1.0 + `uci-usb-gadget` 1.0.0 (GPL-2.0/GPL-2.0-only,
  Miguel Fuertes) — USB gadget overview/configuration UI plus the configfs
  `usb-gadget` service/backend.
- `luci-app-clients` 1.0 (GPL-2.0, akbar-npj) — read-only associated Wi-Fi
  client list backed by `/usr/sbin/sta-list` (`iw station dump`).
- `luci-app-battery` 1.0 (GPL-2.0-only) — adapted JS battery/charger page and
  current-limit helper.
- `luci-app-led-setup` 1.0 (GPL-2.0-only, akbar-npj) — adapted LED role/pattern
  page, plus the selected LED reference files from `msm89xx-scripts` 1.0
  (`leds.sh`, `led-probe`, `etc/config/leds`).
- `luci-app-update-notify` 1.0 (GPL-2.0-only, akbar-npj) — adapted
  package-update-only dashboard notice.
- `luci-app-modem-watchdog` 1.0 (GPL-2.0, giraygokirmak) — adapted minimal
  `wwan`/`qmapmux0.0` bearer watchdog configuration page.
- `luci-app-ufi-voice` 1.0 (GPL-2.0) + `ufivoice.config` reference — adapted
  configuration/status page only.

Explicitly excluded upstream packages include `luci-app-wifi-sta` and the
`msm89xx-scripts` `wifi-sta-*` helpers (wcn36xx-specific `iw` late-STA hooks
and restart-firmware assumptions), the full `ufi-voice`/Asterisk/IMS stack
(`ufi-voice`, `ufi-voice-asterisk`, `diag-efs`, `diag-logtool`, `dongie-ims`),
`msm89xx-firmware-upgrade`, `luci-app-firmware-upgrade`, `reboot-edl`, the
rest of `msm89xx-scripts` (tailscale, sqm-cake, clat, uplink, voip-qos,
time-sync, modemmanager-proto-hotfix), and unrelated apps. The script prints
the complete attribution/exclusion summary.

The local external overlay is then adjusted for santoni as follows:

- SMS Manager: drop the upstream `uci-defaults` scripts (preseeded config,
  service left disabled); patch `sms_manager_autoconfig` to resolve the SIM
  and country prefix through ModemManager (`mmcli -m ... -K` and
  `mmcli -i ... -K` operator-code) instead of QMI/IMSI paths, and never read
  or print IMSI/MSISDN. `--report`/`--status` print only modem, MCC, prefix,
  ports, and `pnumber`. Patch `10_sms_manager_info.js` to obtain modem
  operator/access/signal with `mmcli -m N -K` (the rootfs has no
  `/usr/bin/md_modemmanager` helper), and remove the no-op `sleep` exec calls
  in `sms_manager_readsms.js` that had no rpcd ACL entry. Guard the SMS LED
  helper (`sms_manager_led.sh` and `sms_manager_readsms.js`) against the four
  labels owned by `santoni-led-monitor`; default `lednotify '0'` and no
  `smsled` config. The AT tab keeps its upstream warning: commands require
  ModemManager debug mode and are not available at the default log level.
- USB Gadget: pin RNDIS+ACM (`1d6b:0105`, serial `santoni-sd`, manufacturer
  `Mala980`, product `Santoni OpenWrt`, fixed host/device MACs
  `02:11:22:33:44:55`/`02:11:22:33:44:66`); fix configfs mount detection by
  checking `/proc/mounts` (no `mountpoint`/`truncate` dependency); add a sized
  `dd` fallback for mass-storage images; and replace the old `rc.local`
  manual gadget setup with `S99usb-gadget` and `S99usb-gadget-probe` service
  links. The service backend/hotplug path adds `usb0` to `br-lan`. The custom
  kernel already has the gadget functions built in (`usb_f_rndis`,
  `usb_f_acm`, `libcomposite`, `configfs`, etc.), so the `uci-usb-gadget`
  `kmod-*` package dependencies are intentionally not installed.
- Clients: use upstream `clients.js` and `sta-list` unchanged; its rpcd ACL
  grants exec on `/usr/sbin/sta-list`.
- Battery: upstream PM8916 Lua UI and charge-limit/LED monitors are excluded
  and replaced by a JS page (`status/battery.js`), menu/ACL, `battery-ctl`,
  `battery-settings` and `/etc/config/battery`; supplies are discovered by
  type (`qcom-battery` Battery, `qcom-smbchg-usb` USB). Only writable
  `constant_charge_current` (bounded `100000..1000000` uA, capped at 1 A) and
  `input_current_limit` (`100000..2500000` uA) are exposed; defaults are
  `1000000`/`500000` uA. The driver has no writable `charge_enabled` or
  `constant_charge_voltage_max`, so charge-stop / charge-limit automation is
  unavailable and the page says so.
- LED Setup: adapted to santoni's four user LEDs — `blue:status`,
  `green:status`, `red:status` (AW2013 RGB channels) and `white:flash` (camera
  flash); `mmc0::`/`mmc1::` are excluded. A single arbiter daemon,
  `santoni-led-monitor`, owns all four labels with defaults `wifi ->
  green:status`, `wan`/`data -> blue:status`, `bat_green -> white:flash`
  (mapped so the monitor owns the flash LED, but all `bat_green` default
  patterns are `off`), and all fault roles (`wifi_fault`, `wan_fault`,
  `bat_red`) -> `red:status`. `etc/config/leds` ships all roles `auto`;
  `leds.sh` holds the santoni defaults/pattern table; `led-probe
  --list/--caps/--show/--blink` and the LuCI JS/ACL are adapted. Users can
  override `bat_green` patterns in `/etc/config/leds` or System -> LED Setup
  to enable the flash LED. `ledtrig-timer` is loaded from
  `etc/modules.d/65-ledtrig-timer` for kernel timer blinking.
- Update Notify: adapted to package updates only. The dashboard include
  `99_update-notice.js` reads `/tmp/update-notify.json` written by the
  `/usr/sbin/update-notify` daemon (`apk update` + `apk upgrade --simulate`
  solver count); failed refreshes keep the previous result and retry after
  900 s. The firmware/hotfix JS includes and their ACL paths/actions are
  removed because `firmware-upgrade` is absent.
- Modem Watchdog: upstream page adapted and backed by the minimal
  `/usr/sbin/modem-bearer-watchdog` daemon and `/etc/config/modem-watchdog`.
  It watches netifd `wwan`/its `l3_device` (`qmapmux0.0`), re-drives a stuck
  interface with `ifup`, and optionally probes IPv4 before a bounded
  `ifdown`/`ifup` recovery under a cooldown. Upstream qmicli/`wwan0qmi0`/
  `remoteproc` restart, ICCID tracking and Wi-Fi STA uplink logic are omitted.
- UFI Voice: upstream page/ACL adapted to the santoni config (`wan_iface
  'wwan'`), with a read-only secret-safe `/usr/sbin/ufi-voice-status` helper
  (`stack_installed=false`, `ap_ims=false`, `ims=unavailable`, BusyBox-safe
  timeout). The full user-space VoLTE/Asterisk/ALSA/Python stack is not
  installed; the page shows the unsupported-stack notice and has no missing
  apply helper. The kernel audio card/DSP path exists (below), but calls,
  VoLTE, playback/capture remain unvalidated/unavailable.
- Privacy hardening: `ModemManager` init starts with `LOG_LEVEL="WARN"` so
  IMSI values are not logged to syslog, and `rc.local` filters
  IMSI/ICCID/IMEI/MEID/ESN/equipment ID before persisting boot logs to p1.
  `ufi-voice-status` exposes only operator/state/technology/signal and never
  subscriber or equipment identifiers.

Likewise, the existing `/usr/bin/rmtfs` binary is already built from
`linux-msm/rmtfs` source and matches the santoni partition layout; the
`akbar-npj` rmtfs init is aimed at MSM8916 `by-partlabel` layouts, so the
existing `santoni-bringup` launch was kept.

Important: `wifi-scripts` is not pulled automatically by every package list.
Include it explicitly (it also pulls `ucode-mod-digest`). Without it,
`/sbin/wifi` and `/lib/netifd/wireless` are missing, netifd never creates the
WiFi interface, and `wlan0`/`phy0-ap0` stays down.

Build with the custom `FILES` overlay and package selection, for example:

```bash
make image PROFILE=generic PACKAGES="<base packages> modemmanager qmi-utils \
  curl wpad-basic-mbedtls wifi-scripts iw wireless-regdb \
  luci luci-ssl luci-app-firewall luci-proto-modemmanager" \
  FILES=/path/to/openwrt-files BIN_DIR=/path/to/out
```

The resulting root filesystem is resized/packed as a 740 MiB ext4 image to fit
the 741 MiB (`1517568` sectors) `/dev/mmcblk1p2` partition with 1 MiB slack:

```bash
staging_dir/host/bin/make_ext4fs -L rootfs -l 740M -b 4096 -m 0 \
  -T "$(date +%s)" newroot.ext4 root-armsr
gzip -9 -n -c newroot.ext4 > newroot.ext4.gz
```

Flash it from the p1 upgrade helper (or write the image directly to
`/dev/mmcblk1p2` while the phone is booted from p1/initramfs). Keep the p1
boot partition and its boot files unchanged.

### Firmware (not in this repository)

Proprietary firmware blobs are not stored in the public repository. Copy the
needed files from a private Android dump into the rootfs `/lib/firmware`,
including:

- modem/MSS firmware (`modem.mdt` and segments, `mba.mbn`, `modem_pr/mcfg/...`)
- WCNSS/WiFi/Bluetooth firmware and calibration (`wcnss.*`, `wlan/prima/...`)
- ADSP firmware if audio/DSP bring-up is needed (`adsp.*`)
- Adreno 505 GPU firmware under `/lib/firmware/qcom/`:
  `a530_pm4.fw`, `a530_pfp.fw`, `a530v3_gpmu.fw2`

The rootfs also retains the old static aarch64 `/usr/bin/rmtfs` (there is no
official OpenWrt 25.12 `rmtfs` package) and local SIM/modem helper scripts.
Never commit firmware blobs, IMEI/IMEI2, `modemst*`, `persist`, or SIM
identifiers to the repository.

### Kernel modules

Install the kernel modules into the rootfs:

```sh
tar -xJf modules-7.3.11-chewy.tar.xz -C /
```

The build script creates top-level symlinks under
`/lib/modules/7.3.11-chewy/*.ko` for every module. This is required because
OpenWrt's `kmodloader` only scans the top-level module directory and does not
recurse into `kernel/`.

Custom module lists in `/etc/modules.d/` are kept to modules present in this
kernel build:

- `70-venus`: `mc videodev videobuf2_common videobuf2_v4l2
  videobuf2_memops videobuf2_dma_contig v4l2_mem2mem venus_core venus_dec
  venus_enc` — creates `/dev/video0` (decoder) and `/dev/video1` (encoder).
- `80-msm`: `msm` — loads the DRM/MSM driver as a module and pulls in the GPU
  firmware/display stack.
- `81-audio`: `q6afe_clocks snd_soc_simple_amplifier
  snd_soc_msm8916_digital snd_soc_msm8916_analog q6afe_dai q6asm_dai q6routing
  q6voice_dai snd_soc_apq8016_sbc` — brings up the santoni sound card
  (`/proc/asound/cards` shows `0 [xiaomisantoni]: xiaomi-santoni`). No ALSA
  user-space utilities/library (`alsa-utils`/`alsa-lib`) are installed, so
  audio playback/capture and the VoLTE voice stack are not validated.
- `65-ledtrig-timer`: `ledtrig-timer` — kernel timer trigger used for the RGB
  status and flash LED blink patterns.
- `60-leds-qcom-flash`: flash LED driver, plus entries covering PHY, I2C,
  conntrack and nftables support.

OpenWrt 25.12 rootfs images may contain `/etc/modules.d` entries for modules
that this kernel does not build (for example generic `6.12.122` modules).
`scripts/openwrt/clean-modules-d.sh` drops entries whose `.ko` is absent from
`/lib/modules/7.3.11-chewy` so kmodloader does not log missing-module errors on
every boot. It also removes dangling `/etc/modules-boot.d` symlinks left by
package metadata for those deleted entries. The verified rootfs has 20 pruned
`/etc/modules.d` files (42 module entries) and 3 valid `/etc/modules-boot.d`
links (`libphy`, `mii`, `phylink`).

## 3. Networking, USB gadget, and WiFi AP

### LAN bridge and USB RNDIS

`/etc/config/network` has a static `lan` interface on `br-lan`
(`192.168.13.1/24`) and the native ModemManager `wwan` interface (section 4).
The bridge device must include:

```text
config device
    option name 'br-lan'
    option type 'bridge'
    option bridge_empty '1'
```

Without `bridge_empty '1'`, netifd does not create an empty `br-lan` at boot;
the LAN interface reports `NO_DEVICE`, dnsmasq generates no DHCP range, and the
USB gadget never gets its IPv4 address. Do not rely on a static `list ports
'usb0'` entry: the `usb-gadget` service creates the configfs gadget after
netifd starts, so `usb0` does not exist yet when netifd builds the bridge; the
hotplug/backend path adds it to `br-lan` once created.

`/etc/init.d/usb-gadget` (`S99usb-gadget`, config `/etc/config/usbgadget`)
sets up the configfs gadget (`1d6b:0105`, RNDIS + ACM, fixed serial/MACs)
using the kernel's built-in gadget functions; the backend/hotplug path adds
`usb0` to `br-lan`, and the service starts the USB ACM debug shell on
`ttyGS0` once the UDC is bound. `/etc/rc.local` only persists filtered boot
logs to `/mnt/mmcblk1p1` and no longer creates the gadget manually. After
boot, dnsmasq serves `192.168.13.100-192.168.13.249` on UDP/67 and the host
receives a DHCP lease (e.g. `192.168.13.203/24`). The USB gadget
re-enumerates automatically after a normal reboot; with the fixed bring-up
wait it appears roughly 30 seconds after reboot.

### WiFi AP

`/etc/config/wireless` defines `radio0` (`mac80211`, 2.4 GHz, channel 11,
HT20) and one AP interface (`OpenWrt`, open encryption on the reference
config, `lan` network, MAC `02:11:22:33:44:77`). OpenWrt 25.12 `wifi-scripts`
names the AP netdev `phy0-ap0` (not `wlan0`) and adds it to `br-lan`.

`santoni-bringup` starts WCNSS remoteproc2 before ADSP and modem, waits for the
wiphy (`phy0`) or wireless netdev rather than the legacy `wlan0` name, then
runs ADSP, rmtfs, SIM provisioning and modem power-on. The wifi hotplug script
calls `/sbin/wifi config` and `ubus call network.wireless retry` once the
wiphy appears, so the AP comes up without manual intervention.

### Firewall4 / nftables

OpenWrt 25.12 defaults to `firewall4` and nftables. The `wan` zone includes
`wan`, `wan6`, and `wwan` with masquerading and `mtu_fix`; `lan` forwards to
`wan`; `syn_flood` is enabled in the defaults. At runtime the rules are in
table `inet fw4`:

- `chain syn_flood` contains `limit rate 25/second burst 50 packets return`
  followed by a drop rule.
- `chain srcnat_wan` contains `meta nfproto ipv4 masquerade`.
- `chain accept_to_wan` matches `oifname "qmapmux0.0"`.

The cellular supervisor detects `fw4`/nftables by checking
`nft list chain inet fw4 syn_flood` (with an iptables fallback for older
rootfs), reloads the firewall after `wwan`/`qmapmux0.0` appears, and
self-heals if the chain is missing.

## 4. Cellular data path (IPA/QRTR/QMI + native netifd modemmanager)

The modem path uses mainline MSS remoteproc + QRTR + IPA v2.x/BAM + RMNET:

- `rmnet_ipa0` carries `ETH_P_MAP`/QMAP traffic on IPA AP_MODEM endpoints and
  needs a QMAP mux netdev (`rmnet_data*` or ModemManager `qmapmux0.0`).
- QMI diagnostics use `qrtr://0` rather than `/dev/cdc-wdm*`:

  ```sh
  /usr/local/sbin/qmicli-new -d qrtr://0 --dms-get-operating-mode
  /usr/local/sbin/qmicli-new -d qrtr://0 --nas-get-serving-system
  ```

- On this device, QMI DMS can report operating mode `shutting-down` after a
  reboot. Recovery is `--dms-set-operating-mode=online` followed by
  `--dms-set-operating-mode=reset`. Do not immediately transition
  `offline` -> `online` (returns `InvalidTransition`, QMI error 60).
- ModemManager connects with the native netifd protocol using the APN
  `internet` (`ip-type=ipv4`), which creates `qmapmux0.0@rmnet_ipa0` (mux id 1).
  On santoni the netifd interface `wwan` is:

  ```text
  config interface 'wwan'
      option proto 'modemmanager'
      option device 'qcom-soc'
      option apn 'internet'
      option iptype 'ipv4'
      option metric '100'
      option disable_modem '0'
  ```

  netifd then configures the bearer IPv4 address/prefix, default route
  (metric 100), DNS server (`/tmp/resolv.conf.d/resolv.conf.auto`, reloading
  dnsmasq), and interface membership for firewall4. `ifstatus wwan` reports
  `up: true`, `proto: modemmanager`, and `l3_device: qmapmux0.0`; `ifdown wwan`
  tears the bearer down cleanly and `ifup wwan` recovers automatically
  (observed within ~12 s after a clean boot). The benign
  `ip: SIOCSIFMTU: Invalid argument` message from bearer MTU setup remains.
- The two overlay fixes for the dotted QMAP netdev are the patched netifd
  (kernel `qmapmux0.0` without `DEVTYPE=vlan` treated as a simple device) and
  the minimally fixed official `modemmanager.sh` (skip empty PLMN, tolerant
  initial EPS bearer, transient connect retry, `disable_modem` default `0`).
- For manual WDS testing on IPA, first bind the WDS client with:

  ```
  --wds-bind-mux-data-port="mux-id=1,ep-type=embedded,ep-iface-number=1"
  ```

  Cross-command CID reuse needs `-p` (qmi-proxy) and
  `--client-no-release-cid`; otherwise releasing the CID tears down the call.

### Persistent service (`santoni-cellular`)

The rootfs runs `/usr/local/sbin/santoni-cellular` (source in
`scripts/openwrt/santoni-cellular`) via `/etc/init.d/santoni-cellular`
(`START=95`, source in `scripts/openwrt/santoni-cellular.init`). It is now a
supervisor and deliberately does **not** configure bearer IP/route/DNS:

1. Ensures UCI `network.wwan` uses the native `proto modemmanager`, device
   `qcom-soc`, APN `internet`, `iptype ipv4`, metric `100` and
   `disable_modem 0`, and removes any legacy `ifname` option. The firewall
   `wan` zone includes `wan wan6 wwan`, providing masquerading and `lan` ->
   `wan` forwarding for the cellular interface.
2. Checks QMI DMS operating mode and recovers `shutting-down`/`offline` once
   per boot (`online` then `reset`).
3. Syncs the clock once per boot once data is up. The phone has no
   battery-backed RTC and OpenWrt's `sysfixtime` boot clock comes from rootfs
   file timestamps. The daemon first reads 3GPP network time from the modem
   (`qmicli --nas-get-network-time`), which works even when mobile data is
   blocked, then falls back to a bounded `ntpd -n -q -p pool.ntp.org` run and
   finally HTTPS `Date:` headers. A `/tmp/.santoni-time-synced` flag prevents
   repeated syncing. OpenWrt `sysntpd` remains available for later syncs.
4. Reloads the firewall after `wwan`/`qmapmux0.0` exists so zone rules resolve
   the interface (the firewall starts before the modem creates the mux
   netdev). The daemon verifies that the `syn_flood` chain actually landed,
   retries with `firewall restart` if needed, and self-heals on later loop
   iterations if the chain is missing.

`santoni-bringup` starts rmtfs (`-P -o /etc/rmtfs -r -v -s`) with the persistent
`modemst1`/`modemst2`/`fsc`/`fsg` symlinks, runs `santoni-uim-init` to activate
the USIM provisioning session, and powers the modem on once via ModemManager
instead of spamming `--enable` every second.

## 5. Added Santoni services and helper limitations

- **LEDs**: `/sys/class/leds` exposes `blue:status`, `green:status`,
  `red:status` (`max_brightness=255`), `white:flash` (`max_brightness=16`) and
  `mmc0::`/`mmc1::`. `santoni-led-monitor` (`START=97`) is the only writer for
  the four user lamps; it reads `/etc/config/leds` roles and the pattern table
  in `/usr/share/msm89xx/leds.sh`, combines role states so shared labels cannot
  fight, and drives `ledtrig-timer` patterns. `led-probe` supports
  `--list`, `--caps` (`battery 1`), `--show` and `--blink`. The camera flash
  LED (`white:flash`, `bat_green`) is off by default and can be enabled with
  an overridden `bat_green` pattern. SMS Manager LED notifications are skipped
  for labels owned by this monitor.
- **Battery**: `battery-ctl status` prints `present`, supply names, capacity,
  status, health, voltages/current/temp, charger state, `charge_current`,
  `charge_current_max`, `input_current_limit`, configured limits and
  `charge_stop_supported`. `battery-ctl apply [--wait]` writes only the two
  supported limits; service `battery-settings` (`START=97`) applies them at
  boot. Live status reports `charge_stop_supported=0`: the kernel exposes no
  writable `charge_enabled` or charge-voltage limit, so charging cannot be
  stopped/limited by percentage.
- **Modem watchdog**: `modem-bearer-watchdog` (`START=96`, config
  `/etc/config/modem-watchdog`) runs in procd. It watches netifd `wwan` and its
  `l3_device`; if down for `bearer_down_recover_secs` (default 60) it runs
  `ifup wwan`, and if `probe_target` is set and `probe_fail_threshold` (5)
  consecutive IPv4 pings fail, it performs a bounded `ifdown`/`ifup` under
  `cooldown_seconds` (60). It never touches QMI/wwan0qmi0, remoteproc, or
  subscriber identifiers.
- **Update notice**: `/usr/sbin/update-notify` (`START=99`, config
  `/etc/config/update-notify`) refreshes `apk` and writes
  `/tmp/update-notify.json` (`{"count":N,"checked":EPOCH}`); the dashboard
  reads that file through the restricted rpcd ACL and can dismiss a count.
  Only package updates are shown (no firmware/hotfix banners). When the uplink
  or package repositories are unreachable, `apk update` fails safely, the
  previous result is kept and the daemon retries after 900 s.
- **UFI Voice page**: `/etc/config/ufivoice` has `wan_iface 'wwan'` and stores
  SIP/call settings for a future stack; no `ufi-voiced`, Asterisk, ALSA,
  Python or IMS helper is installed. `ufi-voice-status` emits secret-safe JSON
  (modem state/operator/technology/signal, `stack_installed=false`,
  `ap_ims=false`, `ims=unavailable`, `dsp`, `calls`, `sip`). The kernel sound
  card is present, but `msm89xx/patches/873-asoc-qcom-msm8916-voice.patch` does
  not apply to 7.3.11 and voice routing/calls remain unimplemented.
- **Privacy**: ModemManager runs with `--log-level=WARN`; `/etc/rc.local`
  filters IMSI/ICCID/IMEI/MEID/ESN/equipment ID from persisted p1 logs; p1 boot
  logs are scrubbed; `ufi-voice-status` and SMS autoconfig never emit
  subscriber/equipment identifiers.

## 6. Verified runtime status

Verified with the official OpenWrt 25.12.7 rootfs and `7.3.11-chewy` after a
cold reboot:

- `DISTRIB_ID='OpenWrt'`, `DISTRIB_RELEASE='25.12.7'`,
  `DISTRIB_REVISION='r33553-be3d18fc70'`,
  `DISTRIB_TARGET='armsr/armv8'`, `DISTRIB_ARCH='aarch64_generic'`;
  `apk-tools 3.0.5`; 221 installed packages including LuCI (`luci`,
  `luci-ssl`, `luci-app-firewall`, `luci-proto-modemmanager`),
  `uhttpd`, `rpcd`, `wifi-scripts`, and `ucode-mod-digest` (the adapted
  third-party apps — SMS Manager, USB Gadget, Clients, Battery, LED Setup,
  Update Notify, Modem Watchdog, UFI Voice — are overlaid files plus the
  `uci-usb-gadget` backend, so the apk package count is unchanged).
- LuCI HTTPS responds on `https://192.168.13.1/`; the root login redirects
  to `/cgi-bin/luci/` with an authenticated session cookie, and `rpcd`
  exposes the `luci`, `luci-rpc`, `network`, `system`, `session`, and
  `sms_manager_sms_forward` ubus objects. Pages for overview, battery,
  LED setup, modem watchdog, phone (ufi-voice), USB gadget, clients and SMS
  Manager return HTTP 200; their static JS assets return HTTP 200 at
  `/luci-static/...`; the rpcd file/UCI exec/read ACLs were exercised.
- SMS Manager `sms_manager_autoconfig --report` returns
  `modem=/org/freedesktop/ModemManager1/Modem/0`, `mcc=510`, `prefix=+62`
  and `pnumber=+62` without reading IMSI; `/usr/sbin/sta-list` returns
  `{"stations":[]}` when no Wi-Fi clients are associated; `/usr/sbin/usb-gadget
  status` shows the pinned RNDIS+ACM identity and MACs.
- ModemManager runs with `--log-level=WARN`; boot logs and syslog contain no
  IMSI, ICCID, IMEI, MEID, or ESN values. Sensitive lines are also filtered
  before `rc.local` writes p1 boot logs.
- Native cellular path: `network.wwan` is `proto modemmanager` /
  `device qcom-soc`; `ifstatus wwan` is up with `l3_device: qmapmux0.0`,
  IPv4 bearer address, default route metric 100, DNS and firewall4 NAT /
  `syn_flood` rules. `ifdown wwan` tears down cleanly and automatic `ifup`
  recovers within ~12 s; the patched netifd/protocol show no rename or
  `InvalidArgs` hotplug errors.
- Battery page/helper: `battery-ctl status` reports `capacity=97`,
  `status=Charging`, `charge_current=1000000`, `charge_current_max=1000000`,
  `input_current_limit=500000`, `charge_stop_supported=0`; `battery-ctl apply`
  exits 0 and `battery-settings` runs at boot.
- LED page/daemon: `led-probe --list/--caps/--show/--blink` work; the unified
  monitor starts cleanly with `ledtrig-timer` loaded and drives
  `blue:status`, `green:status` and `red:status` without writer conflicts;
  `white:flash` is owned but stays off (`trigger=none`, brightness `0`) under
  the default `bat_green` patterns.
- Modem watchdog, update-notify and LED monitor services are running at boot;
  `ufi-voice-status` returns the safe JSON described above and the phone page
  renders the unsupported-stack notice. Update-notify's `/tmp/update-notify.json`
  read path was validated with a temporary file and removed; `update-notify
  --once` fails safely when `apk update` cannot reach the repositories.
- Clean boot with MSM8940/santoni DT; remoteproc0/1/2 all `running`; system
  time and timezone (`Asia/Jakarta`, WIB) correct after modem network-time
  sync; `msm`, Venus, audio and nftables modules auto-load; no missing-module
  errors from `kmodloader` for `/etc/modules.d` or `/etc/modules-boot.d`.
  `/proc/asound/cards` shows `0 [xiaomisantoni]: xiaomi-santoni`.
- `br-lan` is up with `192.168.13.1/24`, contains `usb0` and `phy0-ap0`,
  dnsmasq serves DHCP on `0.0.0.0:67` with range
  `192.168.13.100-192.168.13.249`, and the USB host gets an IPv4 lease.
- USB gadget `1d6b:0105` (`Santoni OpenWrt`, RNDIS+ACM) re-enumerates on boot
  with configfs RNDIS IAD/`os_desc` descriptors; IPv4 SSH works and the ACM
  debug shell on `ttyGS0` accepts login over USB. Modem enable requests are
  throttled to one at boot (no repeated enable loop).
- WiFi AP (`wcn36xx`, WCN3620) is up: SSID `OpenWrt`, 2.4 GHz channel 11,
  HT20, txpower 20 dBm, MAC `02:11:22:33:44:77`, netdev `phy0-ap0` UP and
  bridge member, `hostapd: AP-ENABLED`.
- SIM registration succeeds automatically on Telkomsel (`51010`, home
  network) with LTE access technology. The bearer comes back over
  `qmapmux0.0`, gets the carrier IPv4/prefix/gateway, default route metric
  100, DNS `192.168.152.30`, and firewall4 NAT/syn_flood rules are present.
  DNS resolution works. `https://my.telkomsel.com` returns HTTP 200 with
  verified TLS after the modem time sync (`curl` without `-k`,
  `ssl_verify_result=0`).
- On the latest test, external HTTP requests returned the carrier redirect
  `302` to `https://tsel.me/worryfree`, and external HTTPS handshakes were
  reset by the carrier, while the carrier portal itself returned 200. This is
  consistent with the SIM/package quota or carrier policy, not a rootfs or
  modem-bringup failure; the LTE bearer and routing/NAT are active.
- GPU/display driver `msm` loads from module, initializes `msm 1.13.0`, loads
  `qcom/a530_pm4.fw` and `qcom/a530_pfp.fw`, and creates `/dev/dri/card0` and
  `/dev/dri/renderD128` (plus `fb0`).
- Venus video driver creates `/dev/video0` (decoder) and `/dev/video1`
  (encoder). Its `error reading F/W version` log is non-fatal: the vendor
  firmware version string does not match known prefixes, but the driver binds
  and exposes the V4L2 devices.
- `/dev/mmcblk1p2` is mounted as `/` (`ext4`, clean); `/dev/mmcblk1p1` is
  mounted at `/mnt/mmcblk1p1`; boot logs are written there.

Hardware-dependent limitations observed on this unit:

- LCD is physically broken/not installed, so visual display validation is not
  possible.
- Touchscreen (`edt_ft5x06` at I2C address `0x3e`) fails probe; the bus showed
  no ACK at the documented address. Likely absent/disconnected/damaged flex,
  not a kernel configuration issue.
- Charging cannot be stopped or voltage-limited through sysfs: the santoni
  charger exposes only `constant_charge_current` and `input_current_limit`
  (charge current capped at 1 A by the battery info), with no writable
  `charge_enabled`/`constant_charge_voltage_max`.
- Full VoLTE/call support is not available: the sound card/DSP kernel path
  loads, but no ALSA/asterisk/Python user-space stack is installed and the
  akbar voice patch does not apply to 7.3.11; playback/capture unvalidated.
- SMS Manager AT workbench commands require ModemManager debug mode and are
  unavailable at the default `WARN` log level.
- The carrier redirect/HTTPS reset also prevents positive `apk update` /
  upgrade-plan validation for `update-notify`.
- Non-fatal boot/runtime messages remain: `qcom_rng e3000.rng: TRNG support
  not detected`, early `regulatory.db` load failure before rootfs mount
  (WiFi firmware still boots and AP works afterward), flash dummy boost
  regulator warnings, optional little-cluster cpuidle power-domain topology
  cleanup, transient `wifi-scripts: Bug: PHY is undefined for device` before
  wcn36xx registers `phy0` (retried successfully), Venus F/W version warning,
  early netifd `wwan` attempts before the modem appears (`error: couldn't find
  modem`, then recovers), ModemManager hotplug `No 'sysfspath' for object
  ...`/autoconnect `InvalidOperation` warnings, and `ip: SIOCSIFMTU: Invalid
  argument` from bearer MTU setup.

## 7. LTE bands and CA (4G / 4G+) findings

- Modem DMS reports supported LTE bands:
  `1, 3, 5, 7, 8, 38, 39, 40, 41`.
- The LTE band preference is the full supported list:
  `1, 3, 5, 7, 8, 38, 39, 40, 41` (extended query also lists `66, 252,
  255`). `--nas-get-system-selection-preference` confirmed this after
  migration.
- Active serving cell in the latest clean-rootfs boot: LTE band 3 (1800 MHz),
  EARFCN 1850, PLMN 51010 (`TELKOMSEL`), registration `home`, signal quality
  70%, packet service attached (an earlier test on the same SIM camped on LTE
  band 1, EARFCN 500, ~65%).
- DMS capabilities report max TX/RX channel rates `50000000` /
  `100000000` bps and networks `cdma20001x, evdo, gsm, umts, lte, tds`.
- Device hardware supports LTE-A 2CA Cat6 (up to 300/100 Mbps) per
  specifications, and the supported band list includes the usual CA bands
  (B1/B3/B40).
- On the tested Telkomsel network/cells, carrier aggregation was never
  observed or advertised:
  - `--nas-get-lte-cphy-ca-info` returns QMI error 74 `InformationUnavailable`
    both idle and under heavy traffic.
  - `--dsd-get-system-status` reports only `3gpp-so-mask-lte-fdd`.
  - Cell-location shows a single serving cell (e.g. B1 with B3 as neighbor)
    and the network never advertises a secondary cell or CA service-option
    mask.
  - `--nas-get-supported-messages` / `--nas-swi-get-status` return QMI error
    71 `InvalidQmiCommand` on modem firmware
    `MPSS.TA.2.3.c1-00395-8953_GEN_PACK-1_V048 1 [Apr 10 2017 09:00:00]`.

Conclusion: **4G LTE data path is up and registered, and the full band
preference is intact. 4G+ (LTE-A carrier aggregation) is a hardware
capability of the phone (2CA Cat6), but it was not activated/reported by the
current Telkomsel cell/deployment, so 4G+ activation cannot be confirmed on
this network.** A different cell/site or carrier with CA enabled would be
required to validate 4G+ end-to-end. External HTTPS may additionally be
blocked/redirected by the current SIM package quota.

## 8. Helper scripts

- `scripts/openwrt/santoni-cellular`: persistent cellular supervisor —
  ensures native `network.wwan` config, checks/recovers modem operating mode,
  syncs clock once per boot, and reloads/self-heals the firewall. Bearer
  IP/route/DNS are owned by netifd (`proto modemmanager`).
- `scripts/openwrt/santoni-cellular.init`: procd init script (`START=95`).
- `scripts/openwrt/santoni-bringup.init`: OpenWrt init script (`START=35`)
  for remoteprocs, rmtfs, SIM provisioning, and one-shot modem enable.
- `scripts/openwrt/santoni-uim-init`: USIM primary GW provisioning helper.
- `scripts/openwrt/qmicli-new`: wrapper around `/usr/bin/qmicli`.
- `scripts/openwrt/clean-modules-d.sh`: prune `/etc/modules.d` entries for
  modules not shipped by this kernel build and remove dangling
  `/etc/modules-boot.d` symlinks.
- `scripts/openwrt/fetch-akbar-luci-apps.sh`: fetch the pinned
  `akbar-npj/msm8916-openwrt` reference packages into an external `FILES`
  overlay outside this repository, with attribution/exclusions; Santoni
  adaptations live in the local external overlay (patched netifd and
  `modemmanager.sh`, configs, adapted app files, `81-audio` and
  `65-ledtrig-timer` module lists) described in this document.
- `scripts/extract-firmware.sh`: build `/lib/firmware` from a private Android
  hardware dump (run locally; do not commit output).
