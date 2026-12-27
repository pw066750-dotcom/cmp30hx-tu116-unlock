# Scripts

All commands are for **Administrator Windows PowerShell**, except
`verify_video_unlock.ps1` (non-admin). Paths are relative to the repository root.

| Script | Purpose | Status |
|---|---|---|
| `flr_30hx.ps1 -Apply -RestartPnp` | Runtime PCIe FLR + PnP restart to recover the Code 43 device after the v8 EFI | used in successful run |
| `gen2_30hx.ps1 -Apply` | Runtime PCIe Gen2 x16 policy + retrain | used; verified 5.65/5.92 GB/s |
| `verify_video_unlock.ps1` | 24 SM / D3D11VA / CUDA NVDEC / NVENC functional verification | 9/9 PASS (no admin) |
| `gen2_autostart.ps1` | SYSTEM startup wrapper that waits for `nvidia-smi`, runs `gen2_30hx.ps1`, cleans up | Gen2-only; **not yet a full boot-unlock automation** |
| `install_gen2_task.ps1` / `uninstall_gen2_task.ps1` | Register/remove `\CMP30HX\CMP30HX-PCIeGen2-AutoStart` | optional, reversible |
| `probe_mmio_inpout.ps1` | Read-only BAR0 register dump (fuse/PCIe/display) | diagnostics |
| `test_sw_override_30hx.ps1` | Tests whether runtime `EN_SW_OVERRIDE` bypasses the fuse latch | proved locked; diagnostic |
| `probe_30hx.py` | Read-only CUDA driver/device property probe | diagnostics, no admin |

Expected driver files and hashes for the MMIO scripts are listed in
[`tools/README.md`](../tools/README.md).

## Typical successful-state sequence

```powershell
# after the v8 EFI has booted Windows and Device Manager shows Code 43:
.\scripts\flr_30hx.ps1 -Apply -RestartPnp
.\scripts\gen2_30hx.ps1 -Apply
.\scripts\verify_video_unlock.ps1
```

The executed logs from the tested run are under `evidence/`.

## Important

- `gen2_autostart.ps1` alone **does not** solve the post-EFI Code 43 state. If
  the NVIDIA driver is not up (`nvidia-smi` fails), it waits up to ~4 minutes
  and exits without touching the GPU. A full automatic boot sequence still
  needs a post-Booter FLR (planned).
- `flr_30hx.ps1` assumes the GPU is at `01:00.0` and uses the tested PnP
  instance path for `pnputil /restart-device`. Adjust that string for another
  machine. It reads the PCIe capability by walking the cap list and checks
  `DevCap.(bit28)` before issuing FLR.
- `gen2_30hx.ps1` assumes BAR0 is at `0xF6000000` (as on the test machine).
  Change `$bar`/the candidate list if the PCI resource differs.
- Scripts refuse to run if expected services or copied driver files already
  exist; clean them after an interrupted run.
