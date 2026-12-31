# OpenWrt on Xiaomi Redmi 4X (santoni)

This document records the working OpenWrt/SD-card setup for the mainline
Linux `7.3.11-chewy` kernel built by this repository. It covers deployment,
module loading, cellular data, firewall/NTP persistence, verified hardware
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

## 2. Build artifacts and deployment

The CI workflow produces:

- `boot.img`
- `Image.gz`, `Image.gz-dtb`, `msm8940-xiaomi-santoni.dtb`
- `modules-7.3.11-chewy.tar.xz`
- `config`, `System.map`

Install into the OpenWrt rootfs:

```sh
tar -xJf modules-7.3.11-chewy.tar.xz -C /
```

The build script creates top-level symlinks under
`/lib/modules/7.3.11-chewy/*.ko` for every module. This is required because
OpenWrt's `kmodloader` only scans the top-level module directory and does not
recurse into `kernel/`.

### Firmware (not in this repository)

Proprietary firmware blobs are not stored in the public repository. Copy the
needed files from a private Android dump into the rootfs `/lib/firmware`,
including:

- modem/MSS firmware (`modem.mdt` and segments, `mba.mbn`, `modem_pr/mcfg/...`)
- WCNSS/WiFi/Bluetooth firmware and calibration (`wcnss.*`, `wlan/prima/...`)
- ADSP firmware if audio/DSP bring-up is needed (`adsp.*`)
- Adreno 505 GPU firmware under `/lib/firmware/qcom/`:
  `a530_pm4.fw`, `a530_pfp.fw`, `a530v3_gpmu.fw2`

Never commit firmware blobs, IMEI/IMEI2, `modemst*`, `persist`, or SIM
identifiers to the repository.

## 3. Module loading and boot-order fixes

Relevant config choices in `configs/santoni.config`:

- `CONFIG_DRM_MSM=m`: DRM/MSM is a module so the GPU driver probes after the
  rootfs is mounted and `/lib/firmware/qcom/a530_*.fw` can be loaded. When
  built-in it probed before rootfs mount and failed with `-ENOENT`.
- `CONFIG_NETFILTER_XT_MATCH_LIMIT=m`: required by OpenWrt `fw3` rules
  (`-m limit`, including `syn_flood`). Without it, `syn_flood` degenerates to
  an unconditional TCP SYN drop, breaking IPv4 SSH.
- `CONFIG_REGULATOR_QCOM_LABIBB=y`: resolves PMI8950 `pmi8950_labibb`/`lab`
  supplies so the MIPI-DSI path can probe.

Custom module lists in `/etc/modules.d/`:

- `70-venus`: `mc videodev videobuf2_common videobuf2_v4l2
  videobuf2_memops videobuf2_dma_contig v4l2_mem2mem venus_core venus_dec
  venus_enc` — creates `/dev/video0` (decoder) and `/dev/video1` (encoder).
- `80-msm`: `msm` — loads the DRM/MSM driver as a module and pulls in the GPU
  firmware/display stack.

OpenWrt rootfs images may contain `/etc/modules.d` entries for modules that
this kernel does not build. `scripts/openwrt/clean-modules-d.sh` drops entries
whose `.ko` is absent from `/lib/modules/7.3.11-chewy` so kmodloader does not
log missing-module errors on every boot.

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

1. Ensures UCI has a logical `wwan` interface mapped to `qmapmux0.0`:

   ```text
   config interface 'wwan'
       option proto 'none'
       option ifname 'qmapmux0.0'
   ```

   The firewall `wan` zone includes `wan wan6 wwan`, providing masquerading
   and `lan` -> `wan` forwarding for the cellular interface.

2. Finds the active ModemManager bearer, applies its static IPv4 address,
   prefix, gateway, and DNS. The first ModemManager connection after boot can
   time out with `Timed out waiting for link port 'net/qmapmux0.0'`; the daemon
   retries automatically and the next attempt succeeds.
3. Adds a default route with metric 100 and writes the DNS server to
   `/tmp/resolv.conf.d/resolv.conf.auto`, reloading dnsmasq.
4. Reloads the firewall after `qmapmux0.0` exists so zone rules resolve the
   interface (the firewall starts before the modem creates the mux netdev).
   The daemon verifies that the `syn_flood` chain actually landed, retries with
   `firewall restart` if needed, and self-heals on later loop iterations if the
   chain is missing.
5. Because the phone has no battery-backed RTC and boots at 1970, tries a
   bounded `ntpd -n -q -p pool.ntp.org` run for a few seconds once data is up.
   Mobile networks here block or filter UDP/123, so if the year is still before
   2024 it falls back to reading the `Date:` header from
   `https://my.telkomsel.com` (then `https://example.com`) with certificate
   verification skipped only for this clock bootstrap, and sets UTC with
   `date -u -s`. OpenWrt `sysntpd` remains available for later syncs.

## 5. Verified runtime status

Verified on the reference OpenWrt rootfs with `7.3.11-chewy` after flashing
the CI artifact and cold-rebooting into `Linux 7.3.11-chewy #1 SMP PREEMPT Thu
Dec 31 14:22:59 WIB 2026`:

- Clean boot with MSM8940/santoni DT; cpuidle states active; PSCI PC-mode
  switch skipped safely via `force-psci-domains`.
- Shared qcom IOMMU context bank grouping works; IPA/BAM probe without IOVA
  mismatch; `rmnet_ipa0` present.
- `msm`, Venus, and `xt_limit` all auto-load from `/etc/modules.d` on a fresh
  boot with matching module BTF (no manual rebind needed).
- SIM registration succeeds on Telkomsel LTE; data path comes back
  automatically after reboot over `qmapmux0.0`; strict HTTPS request to the
  carrier portal returns HTTP 200 (`ssl_verify=0`); DNS resolves; default
  route and NAT/masquerade are active.
- `xt_limit` present; `syn_flood` chain uses `-m limit ... RETURN` plus DROP;
  IPv4 SSH and LAN/WAN forwarding work. Boot-time clock catch-up via HTTP
  `Date:` sets 2026 time, after which normal TLS verification succeeds.
- GPU/display driver `msm` loads from module, initializes `msm 1.13.0`, loads
  `qcom/a530_pm4.fw` and `qcom/a530_pfp.fw`, and creates `/dev/dri/card0`,
  `/dev/dri/renderD128`, and `fb0`.
- Venus video driver creates `/dev/video0` (decoder) and `/dev/video1`
  (encoder). Its `error reading F/W version` log is non-fatal: the vendor
  firmware version string does not match known prefixes, but the driver binds
  and exposes the V4L2 devices.
- WiFi AP (`wcn36xx`, WCN3620) is usable on 2.4 GHz. Normal `reboot` from
  OpenWrt works and the phone re-enumerates the USB gadget after boot.

Hardware-dependent limitations observed on this unit:

- LCD is physically broken/not installed, so visual display validation is not
  possible.
- Touchscreen (`edt_ft5x06` at I2C address `0x3e`) fails probe; the bus showed
  no ACK at the documented address. Likely absent/disconnected/damaged flex,
  not a kernel configuration issue.
- No sound card is instantiated in the current setup; audio path is not
  validated.
- Non-fatal boot/runtime messages remain: `qcom_rng e3000.rng: TRNG support
  not detected`, missing `regulatory.db`, flash dummy boost regulator
  warnings, optional little-cluster cpuidle power-domain topology cleanup,
  missing OpenWrt firewall include scripts, `FLOWOFFLOAD` unavailable warning,
  and `nlbwmon` netlink/conntrack dump failures.

## 6. LTE bands and CA (4G / 4G+) findings

- Modem DMS reports supported LTE bands:
  `1, 3, 5, 7, 8, 38, 39, 40, 41`.
- The LTE band preference was restored to the full supported list after
  testing; tests that restricted preference to B1/B3 or B3 were temporary.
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

Conclusion: **4G LTE data works and was verified. 4G+ (LTE-A carrier
aggregation) is a hardware capability of the phone (2CA Cat6), but it was not
activated/reported by the current Telkomsel cell/deployment, so 4G+
activation cannot be confirmed on this network.** A different cell/site or
carrier with CA enabled would be required to validate 4G+ end-to-end.

## 7. Helper scripts

- `scripts/openwrt/santoni-cellular`: persistent ModemManager bearer +
  IPv4/DNS/route/firewall/clock-sync daemon.
- `scripts/openwrt/santoni-cellular.init`: procd init script (`START=95`).
- `scripts/openwrt/clean-modules-d.sh`: prune `/etc/modules.d` entries for
  modules not shipped by this kernel build.
- `scripts/extract-firmware.sh`: build `/lib/firmware` from a private Android
  hardware dump (run locally; do not commit output).
