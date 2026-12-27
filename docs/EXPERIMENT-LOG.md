# Failure-path log (compressed)

The interesting part of this port was that each TU106→TU116 mismatch produced a
different failure *stage*. The screen often looked similar (`CMPUNLOCKER:
ABORT ...`, power-off instructions), while the log fields moved.

| Run | What changed | Where it stopped | What it revealed |
|---|---|---|---|
| 1 | 40HX EFI accepted 30HX ID; original 40HX payload/FWSEC | `Fwsec`, `DMACTL=0`, `FWSEC_TIMEOUT_DMA` | FWSEC from 40HX did not run on TU116 |
| 2 | TU116 FWSEC extracted from own VBIOS | `FwsecCompletion` timeout, `CPUCTL=0` | WPR2 went up to *wrong* 8 GiB window; TU116 needs `frts=0x17fe00000`, 6 GiB |
| 3 | FWSEC + native 6 GiB FRTS/WPR2 | `Booter`, `mbox0=0x31` | first TU116 booter attempt never executed secure entry |
| 4 | replaced the four-write payload, but still kept the 40HX Booter | `Booter`, `mbox0=0x31` | unchanged failure proved it was the Booter body (not the payload) that had to be replaced |
| 5 | TU116 Booter image `0xe600`, boundary `0x8400`, PATCH_LOC `0x8600`, SIG `b088…` | `Booter`, `mbox0=0x8d` | Booter executed and rejected 8 GiB `WprMetadata` (FRTS mismatch) |
| 6 | `FRAMEBUFFER_BYTES` 8 GiB→6 GiB | Booter **Ok** (`first_halt 33ms`, `mbox0=0`), Windows booted | full boot chain works; driver Code 43; runtime FLR restores driver. Fuses still stock because fuse stage skipped in this diagnostic run |
| 7 | full fuse stage restored; TU116 four-*gate* payload; `fuse::execute` now runs | `FUSE ... Err(Preflight)` after gates opened `post=ffffffff` | `bar_ready` still expected TU106 die `0x166`; TU116 is `0x168` |
| 8 | `bar_ready` accepts `0x166|0x168` | **FUSE RESULT Ok**: `sms=24`, `ttu=1`, `LCAP=00453d03` | Windows Code 43 expected; runtime FLR recovers driver; fuse readback confirms video/TPC unlock |
| 9 | v9 adds post-fuse FLR inside EFI (`app/src/flr.rs`), after all BAR0 work and before handoff | **EFI FLR Ok** (`L0000011`, `L0000013`); Windows boots without Code 43 | the Windows runtime-FLR step is no longer needed on the normal path |
| 10 | auto-restart Wallpaper Engine only on the Code 43 fallback path | EFI-FLR boot: wallpaper PID starts before the startup task and is not restarted | with the driver ready before logon, Wallpaper Engine picks its configured NVIDIA preference by itself |
| 11 | startup task re-arms one-shot `BootNext=Boot0004` each boot and removes our slot from BootOrder | `BootCurrent=4`, EFI FLR Ok, task exits 0 and re-arms again | firmware rewrites BootOrder after a BootNext boot; a static BootOrder-first EFI does not persist |

## Why FLR — runtime first, then inside the EFI

After the fuse stage, the driver fails with `CM_PROB_FAILED_POST_START`
(Code 43) in the v8 flow. This is a known TU116 post-Booter state issue.
Our first working version issued a PCIe Function-Level Reset from Windows:

- `DevCap=0x112C8DE1`, bit 28 = 1 (FLR capable); PMCSR was D3, forced to D0;
- clear BME, wait Transactions Pending clear, set DevCtl bit15 for 100 ms,
  restore BAR/command/PM state, then `pnputil /restart-device`.

After that the device is `Status=OK`, `nvidia-smi` works, and the fuse-shadow
readback is still unlocked. The FLR is not doing the unlock; it just allows the
driver to start.

v9 moves the same reset into the EFI, after the fuse/rebar work and just before
the Windows Boot Manager handoff. It walks the PCIe capability list, verifies
`DevCap` bit 28, clears BME, waits Transactions Pending, sets `DevCtl` bit15,
keeps 100 ms silence, restores BAR/config and verifies readback. FLR failure is
fail-open (logged, handoff continues), so the original runtime-FLR task remains
the fallback. Result: Windows boots with `Status=OK` and no Code 43, before any
user startup applications load.

## Boot replay after discovering firmware rewrites BootOrder

The firmware on the MSI H81M-E33 V6.8 does not keep our EFI slot first in
`BootOrder` after a BootNext boot (observed: `[2,3,0,...]` became
`[3,0,2,...]`, and later `[4,3,0,...]` became `[3,0,4,...]`). A static
BootOrder-first design therefore cannot guarantee the EFI runs on every boot.

The working design is:

1. v9 EFI lives at `\EFI\30HX\BOOTX64.EFI`; its UEFI entry is Boot0004.
2. `scripts/bootnext_arm.py` (called by the SYSTEM startup task after every
   successful boot) removes Boot0004 from BootOrder, writes `BootNext=Boot0004`,
   and verifies both variables.
3. The firmware consumes BootNext once; on the next boot the task re-arms it.
4. If the EFI ever hangs, BootNext has been consumed and the normal BootOrder
   (Windows Boot Manager) still works; F11 lets you pick Windows Boot Manager.

Verified in two consecutive reboots: `BootCurrent=4` with
`BootNext` re-armed for the following boot, `BootOrder` back to
`[3,0,5,6,1]`, no Code 43, no wallpaper restart, and `verify_video_unlock.ps1`
9/9 PASS.

## Mistakes corrected along the way

- First `memset` of "known" fields assumed 40HX/TU106 values for FRTS window,
  WprMetadata, Booter image, booter placement, signature location, and die ID.
  Each had to be changed separately for TU116.
- An early attempt wrote `OPT_NVDEC_DISABLE` directly in a four-write Booter
  payload *without* the Row0/1 re-sense + `EN_SW_OVERRIDE` sequence. That did
  not persist: after FLR the fields were stock. The working v8 uses the full
  fuse-shadow stage.
- The first FLR script read `DevCap2` at `cap+0x24` for the FLR capability bit;
  the check belongs in `DevCap` at `cap+0x04`. Corrected before any FLR write.
- BootNext experiments initially looked persistent because the first boot left
  the EFI slot first; a later boot revealed the firmware rewrites BootOrder.
  That is why the final design re-arms `BootNext` from the Windows startup task
  every boot instead of relying on BootOrder.

## Evidence highlights

- v9 FUSE+FLR success: `evidence/pre-efi/L0000013.LOG`
- v9 fuse readback: `evidence/mmio/post-v9-afterflr-fuses.json`
- Run 8 (pre-FLR) fuse success: `evidence/pre-efi/L0000008.LOG`
- Run 7 preflight/die failure: `evidence/pre-efi/L0000007.LOG`
- Runtime FLR recovery (fallback): `evidence/flr/flr-20261227-103912.log`
- Auto BootNext loop log: `evidence/automation/unlock-autostart.log`
- Functional verification after auto-arm loop: `evidence/post-unlock/verify-autoarm-loop.txt`
- PotPlayer NVDEC capture: `evidence/post-unlock/potplayer-gpu-check-113820.txt`
- CUDA SM count: `evidence/post-unlock/cuda-device.json`

See `docs/RESULTS.md` for the final state and `worklog.md` is not included raw
because it contains local notes; this is the cleaned technical summary.
