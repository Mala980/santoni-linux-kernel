# santoni-linux-kernel

GitHub Actions build pipeline for a **mainline Linux kernel on Xiaomi Redmi 4X (santoni / MSM8940)**,
intended to boot an official **OpenWrt 25.12.7** rootfs from a microSD card (dual-boot, internal Android data untouched).

## Hardware support targeted by this kernel

| Hardware | Driver / DT |
| --- | --- |
| CPU/GPU | MSM8940 / Adreno 505 (`msm8940.dtsi`, `msm8940-xiaomi-santoni.dts`) |
| Display | MDSS/DSI + `xiaomi,santoni-hx8394f-boe` (HX8394F BOE) / `xiaomi,santoni-ili9881c-*` (EBBG) |
| Touchscreen | EDT FT5x06 (`edt,edt-ft5406` on I2C) |
| Flash LED | PMI8950 SPMI flash (`qcom,spmi-flash-led-v1`, driver `leds-qcom-flash-v1`) |
| Status LEDs | AW2013 RGB (`awinic,aw2013`) |
| Cellular data | MSS remoteproc (`qcom_q6v5_mss`), QRTR, RMNET, mainline IPA v2.x/BAM, QMI, native netifd `proto modemmanager` |
| WiFi | WCNSS remoteproc (`qcom_wcnss_pil`) + `wcn36xx` (WCN3620) |
| Bluetooth / GPS | WCNSS subsystem, QDSP6 |
| Audio | MSM8916 digital/analog + q6afe/q6asm/q6routing (`xiaomi-santoni` sound card) |
| Power / battery | PM8937 + PMI8950 (SPMI, SMB2 charger, fuel gauge, WLED backlight, haptics); `qcom-battery` + `qcom-smbchg-usb` supplies |
| USB | USB gadget/configfs (RNDIS/ECM/NCM/Mass Storage/ACM) |

The default source is the official **Linux 7.3.11** tarball from
[kernel.org](https://cdn.kernel.org/pub/linux/kernel/v7.x/linux-7.3.11.tar.xz).
MSM89x7/MSM8940/santoni support is carried as a numbered patch series in `patches/`, split by
subsystem and applied in lexical order. The platform patch series is ported from the
[`msm89x7-mainline/linux`](https://github.com/msm89x7-mainline/linux) `barni2000/msm89x7/7.3-develop`
branch (based on Linux 7.3.8), rebased onto 7.3.11, followed by santoni-specific fixes.

## Repository layout

```
.github/workflows/build-kernel.yml   GitHub Actions workflow
configs/pmos-qcom-msm89x7.config     Base postmarketOS msm89x7 kernel config
configs/santoni.config               Extra fragment (built-in modem/WiFi/LED/display/OpenWrt rootfs)
docs/OPENWRT-SANTONI.md              OpenWrt 25.12.7 deployment, native ModemManager/netifd,
                                     adapted apps, WiFi/cellular/CA status, limitations
patches/                             Numbered git-format-patch style patches
scripts/build-kernel.sh              Reproducible build script used by CI/local builds
scripts/mkbootimg.py                 Dependency-free Android boot v0 image packer (4096-byte pages)
scripts/extract-firmware.sh          Build /lib/firmware from an Android santoni hardware dump
scripts/openwrt/                     Santoni bring-up, cellular supervisor/init, UIM helper,
                                     modules.d cleanup, external overlay fetch for pinned
                                     third-party LuCI apps
```

## Build via GitHub Actions

```bash
gh workflow run build-kernel.yml -f release_tag=v7.1.3-r1
gh run watch
```

Inputs:

- `kernel_version` (default `7.3.11`; downloaded from `cdn.kernel.org`)
- `root_dev` (default `/dev/mmcblk1p2`; on santoni the microSD card is `mmcblk1` and internal eMMC is `mmcblk0`)
- `release_tag` (optional: publish assets as GitHub Release)

Artifacts produced:

- `boot.img` — Android boot image (pagesize 4096, base `0x80000000`, matching the santoni bootloader geometry)
  with kernel `Image.gz` + appended `msm8940-xiaomi-santoni.dtb` and cmdline
  `console=ttyMSM0,115200n8 console=tty0 root=/dev/mmcblk1p2 rootfstype=ext4 rootwait rw init=/sbin/init`
- `Image.gz`, `Image.gz-dtb`, `msm8940-xiaomi-santoni.dtb`
- `modules-<kernelrelease>.tar.xz` — kernel modules to unpack into the OpenWrt rootfs;
  includes flattened top-level `*.ko` symlinks required by OpenWrt `kmodloader`
- `config`, `System.map`

## Local build

```bash
KERNEL_VERSION=7.3.11 ROOT_DEV=/dev/mmcblk1p2 \
./scripts/build-kernel.sh ./work
```

Requires `clang`, `lld`, `llvm`, `dwarves`, `bc`, `bison`, `flex`, `libssl-dev`, `libelf-dev`, `xz-utils`, `zstd`, `python3`, `curl`.

## Using the kernel with an OpenWrt 25.12.7 SD card

1. Back up the phone boot partition first (`boot.img` from TWRP/root dump).
2. Write the 4 GB SD card with the reference layout:
   - p1: 60 MB ext4 boot partition (UUID `b52b9da9-d216-4648-af1f-c0aead51599d`)
   - p2: rootfs ext4, grown to fill the card, UUID `434467c7-bcbb-4ac9-bb6d-1e07e688d609`
   (`xiaomi-santoni.img.gz` already has this layout; replace p2 contents with the official OpenWrt rootfs or resize in place.)
3. Flash the new kernel to the phone boot partition:
   ```bash
   fastboot flash boot boot.img
   ```
4. Use the latest stable official OpenWrt rootfs (`25.12.7`, target `armsr/armv8`,
   profile `generic`, arch `aarch64_generic`, `apk`-based) from
   <https://downloads.openwrt.org/releases/25.12.7/targets/armsr/armv8/> or the matching
   ImageBuilder. Include the extra packages listed in
   `scripts/openwrt/openwrt-packages.txt` (`modemmanager qmi-utils curl
   wpad-basic-mbedtls wifi-scripts iw wireless-regdb luci luci-ssl
   luci-app-firewall luci-proto-modemmanager`); `wifi-scripts`
   must be selected explicitly so `/sbin/wifi` and `/lib/netifd/wireless` exist, and LuCI
   packages are needed for the web UI. In the rootfs `/etc/config/network`, set
   `option bridge_empty '1'` on the `br-lan` device so netifd creates the bridge before
   the USB gadget service adds `usb0`, and configure `network.wwan` for the native
   netifd ModemManager protocol:
   ```text
   config interface 'wwan'
       option proto 'modemmanager'
       option device 'qcom-soc'
       option apn 'internet'
       option iptype 'ipv4'
       option metric '100'
       option disable_modem '0'
   ```
   Add `wwan` to the `wan` firewall zone. netifd then owns the bearer IPv4 address,
   default route, DNS and firewall interface membership. Use the two external-overlay
   fixes from `docs/OPENWRT-SANTONI.md`: the patched `sbin/netifd` (treats santoni's dotted
   `qmapmux0.0` netdev without `DEVTYPE=vlan` as a simple device) and the minimally fixed
   `lib/netifd/proto/modemmanager.sh` (skip empty PLMN, tolerate initial EPS bearer,
   transient connect retry, `disable_modem` default `0`). Pack a 740 MiB ext4 image for the
   741 MiB p2.
   The selected `akbar-npj` apps (`luci-app-sms-manager`, `luci-app-usb-gadget` +
   `uci-usb-gadget`, `luci-app-clients`, `luci-app-battery`, `luci-app-led-setup`,
   `luci-app-update-notify`, `luci-app-modem-watchdog`, `luci-app-ufi-voice`) are fetched
   at the pinned commit `a94225b82efb1d83099da10476584233499cee20` into an external overlay
   with `scripts/openwrt/fetch-akbar-luci-apps.sh /path/outside/repo/openwrt-files`
   and are **not** stored in this GPL-2.0-only repository (`luci-app-sms-manager` is
   GPL-3.0; other apps carry their upstream GPL-2.0/2.0-only licenses). Apply the Santoni
   overlay adjustments documented in
   [`docs/OPENWRT-SANTONI.md`](docs/OPENWRT-SANTONI.md) (ModemManager autoconfig without
   IMSI, pinned RNDIS+ACM identity/MACs, USB backend fixes, disabled SMS service and SMS LED
   guard, JS battery page with 1 A/current-limit controls, unified santoni LED monitor with
   RGB defaults and flash LED off by default, package-only update notice, minimal `wwan`/`qmapmux0.0` bearer
   watchdog, and UFI voice configuration/status page without the unsupported VoLTE stack)
   before building. Do not install `uci-usb-gadget` or other 6.12 `kmod-*` dependencies:
   this kernel already has the USB gadget functions built in. `luci-app-wifi-sta` is
   intentionally excluded.
5. Unpack `modules-<kernelrelease>.tar.xz` into the OpenWrt rootfs (`/lib/modules/<kernelrelease>/`),
   run `scripts/openwrt/clean-modules-d.sh` to prune unavailable module entries (and dangling
   `/etc/modules-boot.d` links), and copy private
   firmware extracted from Android into `/lib/firmware` (see `scripts/extract-firmware.sh`). GPU/display
   firmware (`qcom/a530_pm4.fw`, `qcom/a530_pfp.fw`, `qcom/a530v3_gpmu.fw2`) is loaded after rootfs mount
   because `CONFIG_DRM_MSM=m`. Add the custom module lists from the external overlay:
   `etc/modules.d/81-audio` (q6afe/q6asm/q6routing/MSM8916 sound card), `65-ledtrig-timer`
   (kernel timer trigger for LED patterns), `70-venus`, `80-msm` and `60-leds-qcom-flash`.
6. Install the OpenWrt helpers from `scripts/openwrt/` into their target paths (`santoni-bringup.init`
   as `/etc/init.d/santoni-bringup`, `santoni-cellular` as `/usr/local/sbin/santoni-cellular`,
   `santoni-cellular.init` as `/etc/init.d/santoni-cellular`, `santoni-uim-init` and `qmicli-new` under
   `/usr/local/sbin`, plus `rc.local` and the configs/helpers described in the docs, including
   `/etc/init.d/usb-gadget` + `/etc/config/usbgadget`, `battery-settings` + `battery-ctl`,
   `santoni-led-monitor` + `led-probe` + `/usr/share/msm89xx/leds.sh` + `/etc/config/leds`,
   `modem-bearer-watchdog` + `/etc/config/modem-watchdog`, `update-notify` +
   `/etc/config/update-notify`, and `ufi-voice-status` + `/etc/config/ufivoice`, all from the
   external app overlay; `rc.local` only persists filtered boot logs while the service creates
   the USB gadget. Keep the static aarch64 `/usr/bin/rmtfs` binary since OpenWrt has no official
   package for it. `santoni-cellular` is a supervisor only (UCI validation, modem-online recovery,
   clock sync, firewall self-heal); netifd owns the bearer data path.
7. Boot with the SD card inserted. See [`docs/OPENWRT-SANTONI.md`](docs/OPENWRT-SANTONI.md)
   for the full OpenWrt 25.12.7 setup, native ModemManager/netifd notes, `firewall4`/nftables
   rules, WiFi AP (`wcn36xx`, `phy0-ap0`), clock sync over QMI network time, adapted app
   details, hardware status, LTE/4G+ CA findings, and limitations (broken LCD/touchscreen,
   no charge-stop/voltage limit, no full VoLTE user-space stack, SMS AT requires ModemManager
   debug level, carrier HTTPS redirect/quota blocking update checks). WiFi uses
   `wpa_supplicant`/`hostapd`; status LEDs appear as LED class devices under `/sys/class/leds`.

## Firmware

Proprietary firmware blobs (Modem, WCNSS/WiFi, ADSP, Adreno GPU, etc.) are **not** stored in this repository,
nor are IMEI, `modemst*`, `persist`, or SIM identifiers. Dump firmware from the running Android device
(`/vendor/firmware_mnt/image`, `/system/etc/firmware`, `/data/vendor/wifi`) and copy it into the OpenWrt
rootfs `/lib/firmware` (or package it as a private artifact).

## License

This repository is licensed under the **GNU General Public License v2.0 only**
(`GPL-2.0-only`), matching the Linux kernel patches and drivers it carries.
See [`LICENSE`](LICENSE) for the full license text. The optional third-party
LuCI overlay fetched by `scripts/openwrt/fetch-akbar-luci-apps.sh` is not part
of this repository; `luci-app-sms-manager` is GPL-3.0 (Rafał Wabik / IceG,
eko.one.pl forum), and the other selected reference packages retain their
upstream GPL-2.0/2.0-only licenses and remain outside the GPL-2.0-only tree.

## Adding driver patches

Put `git format-patch` files in `patches/` (e.g. `0001-arm64-dts-qcom-msm8940-xiaomi-santoni-....patch`).
The workflow extracts the selected kernel.org tarball, applies every `patches/*.patch` in lexical order and fails if a patch does not apply.
