# Patches

Patch files in this directory (`*.patch`) are applied in lexical order on top of the
official kernel.org tarball `linux-${KERNEL_VERSION}.tar.xz` (default `7.3.11`).

The series contains:

- `0001`–`0007`: MSM89x7/MSM8940/santoni platform support, ported from the
  `msm89x7-mainline/linux` branch `barni2000/msm89x7/7.3-develop` (based on Linux
  7.3.8), split by subsystem:
  - dt-bindings
  - arm (32-bit) DTS/configs
  - arm64 DTS/configs and panels
  - DRM/MSM and generated panel drivers
  - mainline IPA v2.x support (replaces the old out-of-tree IPA2-lite driver)
  - remaining drivers (clk, cpuidle, interconnect, IIO SMGR, input, LEDs, power, remoteproc, WCNSS, etc.)
  - soc/audio/QRTR/headers/misc
- `0008`–`0010`: santoni-specific fixes for the little-cluster APCS mux, BOE panel
  selection, and the bootloader-untouched A53 PLL.
- `0011`: convert MSM8940/MSM8953 IPA nodes to the mainline IPA v2.x binding
  (IPA registers/shared window, BAM DMA channels, system-window reservation).
- `0012`: wcn36xx: only configure firmware multicast filtering for STA vifs,
  avoiding firmware status 16 errors when an AP vif is in allmulti mode.
- `0013`: arm64: dts: qcom: msm8937: add `cpu-idle-states` to all eight CPU
  nodes so cpuidle states are usable.
- `0014`: firmware: psci: keep OSI mode when `force-psci-domains` was set by
  firmware; avoids an unsuccessful PSCI PC-mode switch on santoni.
- `0015`: iommu: qcom: share one IOMMU group/domain for devices using the
  same qcom_iommu context bank; fixes the IPA/BAM `0x18` IOVA mismatch.

The base tarball itself comes directly from `https://cdn.kernel.org/`; no fork
repository is checked out during the build. Add any additional fix as a numbered
patch file here; the workflow fails loudly if a patch no longer applies.
