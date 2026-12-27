# Third-party notices / 第三方来源

This is an experimental community project, not an NVIDIA or ASUS product.
It builds on work released by others; their licenses remain in force.

## Cyridd/cmpunlocker (MIT)

- <https://github.com/Cyridd/cmpunlocker> — base for `efi/cmpunlocker-tu116.patch`
  (upstream commit `dcdf63d9bce3000fe796f1b6d14155a44da5049d`).
- License copy: `licenses/cmpunlocker-MIT.txt`.
- The patch is a modified/derived work; the original MIT notice is preserved.

## physicsdolphin/nv-uefi-unlocker (GPL-2.0)

- <https://github.com/physicsdolphin/nv-uefi-unlocker> — used as an external
  tool/reference: `falcgen` V67 payload generation, TU116 booter assets,
  `make-usbroot.ps1 -Family 16`, and FLR/power-state sequencing.
- No nv-uefi-unlocker source code is vendored in this repository. The scripts
  were built after reading its GPL-2.0 source; the top-level project license
  is GPL-2.0 to be compatible.
- License copy: `licenses/nv-uefi-unlocker-GPL-2.0.txt` / top-level `LICENSE`.

## chenxluo/tu102-22g-uefi-unlock (MIT)

- <https://github.com/chenxluo/tu102-22g-uefi-unlock> — `efi/extract_fwsec.py`
  (copied unmodified) for locating/extracting the FWSEC FALCON app from a
  VBIOS.
- License copy: `licenses/chenxluo-MIT.txt`.

## cat3399/cmp40hx-display-unlock (MIT)

- <https://github.com/cat3399/cmp40hx-display-unlock> — `tools/uefi_boot_helper.py`
  (copied) for safe one-shot `BootNext` setup and BootOrder inspection.
- License copy: `licenses/cat3399-MIT.txt`.

## ngthaihoc/CMP30HXmodtoGEN2

- <https://github.com/ngthaihoc/CMP30HXmodtoGEN2> — source of the TU116 shadow
  sequence used as the basis for `scripts/gen2_30hx.ps1` (reimplemented here
  as a PowerShell script with input validation, readbacks, logging and cleanup).

## NVIDIA / ASUS firmware

The repository contains **no NVIDIA VBIOS, FWSEC, Booter or driver binaries**.
Users extract FWSEC from their own VBIOS and obtain nv-uefi-unlocker's public
release/tooling themselves. NVIDIA, GeForce, CMP and ASUS are trademarks of
their respective owners; this project is unaffiliated with them.

## Use at your own risk

The software is provided "AS IS", without warranty of any kind. The authors
are not responsible for hardware damage, data loss, boot failures or terms of
service violations arising from its use.
