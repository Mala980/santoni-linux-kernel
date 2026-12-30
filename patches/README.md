# Patches

Patch files in this directory (`*.patch`) are applied in lexical order on top of
`KERNEL_REPO`/`KERNEL_REF` (default: `msm89x7-mainline/linux` branch
`msm89x7/7.1.3`).

The default base already contains the mainline msm89x7 driver stack for santoni:

- `arm64: dts: qcom: msm8940-xiaomi-santoni` (panel, touch, modem, IPA, WCNSS, PMI8950 flash/charger)
- `remoteproc: qcom_q6v5_mss` / `qcom_q6v5_pas`
- `net: qcom-ipa2-lite`, `rmnet`, `qrtr`
- `wcn36xx` + `qcom_wcnss`
- `leds: leds-qcom-flash-v1` (PMI8950 flash/torch)
- panel drivers: `xiaomi-santoni-hx8394f-boe`, `xiaomi-santoni-ili9881c-*`

Add any additional fix as a numbered `git format-patch` file here; the workflow
will fail loudly if a patch no longer applies.
