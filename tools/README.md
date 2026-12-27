# Tools not embedded in this repository

The PowerShell hardware scripts expect two temporary kernel drivers to be
placed here. They are **not redistributed** in this repository; obtain them
from their original projects and verify the SHA-256 before use.

| Path expected by scripts | SHA-256 | Source used in the test |
|---|---|---|
| `tools/inpoutx64/inpoutx64.sys` | `f8965fdce668692c3785afa3559159f9a18287bc0d53abb21902895a8ecf221b` | inpoutx64 (included in 40HX unlock collections) |
| `tools/inpoutx64/inpoutx64.dll` | `5f27ed4d5cd58a1ee23deeb802e09e73f3a1d884ce2135f6e827f67b171269e7` | same package; must match the `.sys` |
| `tools/ngthaihoc-v3.3.0/windows-v3.0/release/gen2/drivers/WinRing0x64.sys` | `11bd2c9f9e2397c9a16e0990e4ed2cf0679498fe0fd418a3dfdac60b5c160ee5` | [ngthaihoc/CMP30HXmodtoGEN2](https://github.com/ngthaihoc/CMP30HXmodtoGEN2) v3.3.0 |

`uefi_boot_helper.py` is already included in this directory (MIT, from
cat3399/cmp40hx-display-unlock).

The scripts copy the drivers to `System32\drivers` as temporary services,
start them, and stop/delete them at the end. A reboot clears any leftover
driver file; check and remove stale service entries if a previous run was
interrupted.

Running these scripts requires Administrator. They reject pre-existing service
names/files and verify the hashes above before loading anything.
