# Scripts

All commands are for **Administrator Windows PowerShell**, except
`verify_video_unlock.ps1` (non-admin). Paths are relative to the repository root.

| Script | Purpose | Status |
|---|---|---|
| `flr_30hx.ps1 -Apply -RestartPnp` | Runtime PCIe FLR + PnP restart (fallback when Windows shows Code 43) | used for the pre-v9 success and fallback path |
| `gen2_30hx.ps1 -Apply` | Runtime PCIe Gen2 x16 policy + retrain | verified 5.65/5.92 GB/s |
| `verify_video_unlock.ps1` | 24 SM / D3D11VA / CUDA NVDEC / NVENC functional verification | 9/9 PASS (no admin) |
| `gen2_autostart.ps1` | SYSTEM startup task: waits for `nvidia-smi` or Code 43; fallback FLR if needed; Gen2; re-arms BootNext; conditional wallpaper restart | **full boot automation, verified** |
| `bootnext_arm.py` | Removes the EFI slot from BootOrder, sets one-shot `BootNext=Boot0004`, verifies readback | verified |
| `install_gen2_task.ps1` / `uninstall_gen2_task.ps1` | Register/remove `\CMP30HX\CMP30HX-PCIeGen2-AutoStart` | optional, reversible |
| `../tools/uefi_boot_helper.py` | UEFI BootNext/BootOrder helper from cat3399 (MIT) | used for initial boot setup |
| `probe_mmio_inpout.ps1` | Read-only BAR0 register dump (fuse/PCIe/display) | diagnostics |
| `test_sw_override_30hx.ps1` | Tests whether runtime `EN_SW_OVERRIDE` bypasses the fuse latch | proved locked; diagnostic |
| `probe_30hx.py` | Read-only CUDA driver/device property probe | diagnostics, no admin |

Expected driver files and hashes for the MMIO scripts are listed in
[`tools/README.md`](../tools/README.md).

## Normal boot chain (tested)

```text
v9 EFI (fuse + EFI-side FLR) -> Windows no Code 43
  -> SYSTEM task: nvidia-smi ready -> Gen2 -> re-arm BootNext for next reboot
  -> Wallpaper Engine launched by Windows after dGPU ready; not restarted
```

The firmware on this MSI H81M-E33 V6.8 rewrites `BootOrder` after a BootNext
boot. Do not rely on putting the EFI first in `BootOrder`. Let the startup task
call `bootnext_arm.py` every boot: it removes Boot0004 from `BootOrder` and sets
`BootNext=Boot0004`; the firmware consumes it once on the next boot.

## First-time setup

```powershell
# 1. put the built EFI at \EFI\30HX\BOOTX64.EFI on the ESP (admin; mount ESP)
# 2. register the SYSTEM startup task
.\scripts\install_gen2_task.ps1
# 3. arm BootNext for the next boot (or run the task once via Start-ScheduledTask)
python .\scripts\bootnext_arm.py
# 4. reboot; verify after login
.\scripts\verify_video_unlock.ps1
```

The task's log is `logs\unlock-autostart.log` (copy of the test log is under
`evidence/automation/`).

## Fallback sequence (if EFI FLR fails or an old v8 EFI is used)

```powershell
# Windows / Device Manager shows Code 43:
.\scripts\flr_30hx.ps1 -Apply -RestartPnp
.\scripts\gen2_30hx.ps1 -Apply
.\scripts\verify_video_unlock.ps1
```

In the fallback path, `gen2_autostart.ps1` also restarts Wallpaper Engine after
the driver recovers, because it was started while the dGPU was still Code 43.
In the normal v9 EFI-FLR path, the wallpaper process is left alone and
Wallpaper Engine picks its configured NVIDIA GPU directly.

## Important

- `bootnext_arm.py` and `gen2_autostart.ps1` expect Python at
  `C:\Users\*\AppData\Local\Programs\Python\Python*\python.exe` (the path on
  this machine), plus `uefi_boot_helper.py` in this directory or `../tools/`.
  Adjust `Find-Python` for another machine.
- `flr_30hx.ps1` assumes the GPU is at `01:00.0` and uses the tested PnP
  instance path for `pnputil /restart-device`. Adjust that string for another
  machine. It locates the PCIe capability by walking the cap list and checks
  `DevCap` bit28 before issuing FLR.
- `gen2_30hx.ps1` assumes BAR0 is at `0xF6000000` (as on the test machine).
  Change `$bar`/the candidate list if the PCI resource differs.
- Scripts refuse to run if expected services or copied driver files already
  exist; clean them after an interrupted run.
- If the EFI ever hangs: power-cycle, press F11 and choose **Windows Boot
  Manager**; BootNext has been consumed so the normal BootOrder still boots
  Windows. To cancel from Windows, run
  `python .\scripts\uefi_boot_helper.py --cancel-next`.
