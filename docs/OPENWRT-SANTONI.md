# OpenWrt on Xiaomi Redmi 4X (santoni)

This document records the working OpenWrt/SD-card setup for the mainline
Linux `7.3.11-chewy` kernel built by this repository. The root filesystem is
the latest stable official **OpenWrt 25.12.7** (`r33553-be3d18fc70`) for
`armsr/armv8`, profile `generic`, architecture `aarch64_generic`, using
`apk` and `firewall4`/nftables. It covers deployment, module loading, WiFi AP,
cellular data, firewall/NTP persistence, verified hardware status, LTE/CA
findings, and known limitations.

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
installed packages. LuCI is served by
`uhttpd` over HTTPS (`luci-ssl`), with `rpcd`/`uhttpd-mod-ubus` providing the
RPC backend. Both HTTP and HTTPS listeners and root login were verified.
`luci-proto-modemmanager` is the official 25.12.7 netifd protocol/LuCI page
for ModemManager; the existing `wwan` interface intentionally remains
`proto 'none'` so `santoni-cellular` owns IPv4/DNS/route/firewall setup
without double-controlling the bearer. The protocol is available if a new
ModemManager-managed interface is configured later.

`luci-app-sms-manager` from the `akbar-npj` reference (IceG/eko.one.pl) is
not in the official 25.12.7 feeds and was evaluated but not adopted in this
clean build. It is a third-party LuCI/ModemManager app with its own init,
UCI defaults, and LED helpers; adding it later should be done through an SDK
build with testing against this cellular stack. Likewise, the existing
`/usr/bin/rmtfs` binary is already built from `linux-msm/rmtfs` source and
matches the santoni partition layout; the `akbar-npj` rmtfs init is aimed at
MSM8916 `by-partlabel` layouts, so the existing `santoni-bringup` launch was
kept.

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
- Additional entries cover flash LED, PHY, I2C, conntrack and nftables support.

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
(`192.168.13.1/24`) and a `wwan` interface mapped to `qmapmux0.0`. The bridge
device must include:

```text
config device
    option name 'br-lan'
    option type 'bridge'
    option bridge_empty '1'
```

Without `bridge_empty '1'`, netifd does not create an empty `br-lan` at boot;
the LAN interface reports `NO_DEVICE`, dnsmasq generates no DHCP range, and the
USB gadget never gets its IPv4 address. Do not rely on a static `list ports
'usb0'` entry: `rc.local` creates the configfs gadget after netifd starts, so
`usb0` does not exist yet when netifd builds the bridge.

`/etc/rc.local` sets up the configfs gadget (`1d6b:0105`, RNDIS + ACM), attaches
`usb0`/`usb1` to `br-lan`, starts the USB ACM debug shell on `ttyGS0`, and
writes boot logs to `/mnt/mmcblk1p1`. After boot, dnsmasq serves
`192.168.13.100-192.168.13.249` on UDP/67 and the host receives a DHCP lease
(e.g. `192.168.13.203/24`). The USB gadget re-enumerates automatically after a
normal reboot; with the fixed bring-up wait it appears roughly 30 seconds after
reboot.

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

The cellular daemon detects `fw4`/nftables by checking `nft list chain inet
fw4 syn_flood` (with an iptables fallback for older rootfs), reloads the
firewall after `qmapmux0.0` appears, and self-heals if the chain is missing.

## 4. Cellular data path (IPA/QRTR/QMI)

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
- ModemManager connects with:

  ```sh
  mmcli -m 0 --simple-connect="apn=internet,ip-type=ipv4"
  ```

  This creates `qmapmux0.0@rmnet_ipa0` (mux id 1). ModemManager reports the
  operator's static IPv4 settings but does not configure the interface itself.
- For manual WDS testing on IPA, first bind the WDS client with:

  ```
  --wds-bind-mux-data-port="mux-id=1,ep-type=embedded,ep-iface-number=1"
  ```

  Cross-command CID reuse needs `-p` (qmi-proxy) and
  `--client-no-release-cid`; otherwise releasing the CID tears down the call.

### Persistent data service

The rootfs runs `/usr/local/sbin/santoni-cellular` (source in
`scripts/openwrt/santoni-cellular`) via `/etc/init.d/santoni-cellular`
(`START=95`, source in `scripts/openwrt/santoni-cellular.init`). It:

1. Ensures UCI has a logical `wwan` interface mapped to `qmapmux0.0` using
   the modern `device` option (not the old `ifname` option):

   ```text
   config interface 'wwan'
       option proto 'none'
       option device 'qmapmux0.0'
   ```

   The firewall `wan` zone includes `wan wan6 wwan`, providing masquerading
   and `lan` -> `wan` forwarding for the cellular interface.

2. Finds the active ModemManager bearer, applies its static IPv4 address,
   prefix, gateway, and DNS. The first ModemManager connection after boot can
   time out with `Timed out waiting for link port 'net/qmapmux0.0'`; the daemon
   retries automatically and the next attempt succeeds.
3. Adds a default route with metric 100 and writes the DNS server to
   `/tmp/resolv.conf.d/resolv.conf.auto`, creating the directory first and
   reloading dnsmasq.
4. Reloads the firewall after `qmapmux0.0` exists so zone rules resolve the
   interface (the firewall starts before the modem creates the mux netdev).
   The daemon verifies that the `syn_flood` chain actually landed, retries with
   `firewall restart` if needed, and self-heals on later loop iterations if the
   chain is missing.
5. Syncs the clock once per boot once data is up. The phone has no
   battery-backed RTC and OpenWrt's `sysfixtime` boot clock comes from rootfs
   file timestamps. The daemon first reads 3GPP network time from the modem
   (`qmicli --nas-get-network-time`), which works even when mobile data is
   blocked, then falls back to a bounded `ntpd -n -q -p pool.ntp.org` run and
   finally HTTPS `Date:` headers. A `/tmp/.santoni-time-synced` flag prevents
   repeated syncing. OpenWrt `sysntpd` remains available for later syncs.

`santoni-bringup` starts rmtfs (`-P -o /etc/rmtfs -r -v -s`) with the persistent
`modemst1`/`modemst2`/`fsc`/`fsg` symlinks, runs `santoni-uim-init` to activate
the USIM provisioning session, and powers the modem on once via ModemManager
instead of spamming `--enable` every second.

## 5. Verified runtime status

Verified with the official OpenWrt 25.12.7 rootfs and `7.3.11-chewy` after a
cold reboot:

- `DISTRIB_ID='OpenWrt'`, `DISTRIB_RELEASE='25.12.7'`,
  `DISTRIB_REVISION='r33553-be3d18fc70'`,
  `DISTRIB_TARGET='armsr/armv8'`, `DISTRIB_ARCH='aarch64_generic'`;
  `apk-tools 3.0.5`; 221 installed packages including LuCI (`luci`,
  `luci-ssl`, `luci-app-firewall`, `luci-proto-modemmanager`),
  `uhttpd`, `rpcd`, `wifi-scripts`, and `ucode-mod-digest`.
- LuCI HTTPS responds on `https://192.168.13.1/`; the root login redirects
  to `/cgi-bin/luci/` with an authenticated session cookie, and `rpcd`
  exposes the `luci`, `luci-rpc`, `network`, `system`, and `session` ubus
  objects.
- Clean boot with MSM8940/santoni DT; remoteproc0/1/2 all `running`; system
  time and timezone (`Asia/Jakarta`, WIB) correct after modem network-time
  sync; `msm`, Venus, and nftables modules auto-load; no missing-module
  errors from `kmodloader` for `/etc/modules.d` or `/etc/modules-boot.d`.
- `br-lan` is up with `192.168.13.1/24`, contains `usb0` and `phy0-ap0`,
  dnsmasq serves DHCP on `0.0.0.0:67` with range
  `192.168.13.100-192.168.13.249`, and the USB host gets an IPv4 lease.
- USB gadget `1d6b:0105` (`Santoni OpenWrt`, RNDIS+ACM) re-enumerates on boot;
  IPv4 SSH works and the ACM debug shell on `ttyGS0` is available. Modem
  enable requests are throttled to one at boot (no repeated enable loop).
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
- No sound card is instantiated in the current setup; audio path is not
  validated.
- Non-fatal boot/runtime messages remain: `qcom_rng e3000.rng: TRNG support
  not detected`, early `regulatory.db` load failure before rootfs mount
  (WiFi firmware still boots and AP works afterward), flash dummy boost
  regulator warnings, optional little-cluster cpuidle power-domain topology
  cleanup, transient `wifi-scripts: Bug: PHY is undefined for device` before
  wcn36xx registers `phy0` (retried successfully), and Venus F/W version
  warning.

## 6. LTE bands and CA (4G / 4G+) findings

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

## 7. Helper scripts

- `scripts/openwrt/santoni-cellular`: persistent ModemManager bearer +
  IPv4/DNS/route/firewall/clock-sync daemon.
- `scripts/openwrt/santoni-cellular.init`: procd init script (`START=95`).
- `scripts/openwrt/santoni-bringup.init`: OpenWrt init script (`START=35`)
  for remoteprocs, rmtfs, SIM provisioning, and one-shot modem enable.
- `scripts/openwrt/santoni-uim-init`: USIM primary GW provisioning helper.
- `scripts/openwrt/qmicli-new`: wrapper around `/usr/bin/qmicli`.
- `scripts/openwrt/clean-modules-d.sh`: prune `/etc/modules.d` entries for
  modules not shipped by this kernel build and remove dangling
  `/etc/modules-boot.d` symlinks.
- `scripts/extract-firmware.sh`: build `/lib/firmware` from a private Android
  hardware dump (run locally; do not commit output).
