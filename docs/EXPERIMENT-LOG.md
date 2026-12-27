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

## Why runtime FLR?

After the fuse stage, the driver fails with `CM_PROB_FAILED_POST_START`
(Code 43). This is a known TU116 post-Booter state issue. We issue a PCIe
Function-Level Reset from Windows:

- `DevCap=0x112C8DE1`, bit 28 = 1 (FLR capable); PMCSR was D3, forced to D0;
- clear BME, wait Transactions Pending clear, set DevCtl bit15 for 100 ms,
  restore BAR/command/PM state, then `pnputil /restart-device`.

After that the device is `Status=OK`, `nvidia-smi` works, and the fuse-shadow
readback is still unlocked. The FLR is not doing the unlock; it just allows the
driver to start.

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
- BootNext experiments: the firmware appended the one-shot test entry to
  BootOrder after boot (it was removed after each test). BootOrder itself was
  never changed by the helper.

## Evidence highlights

- Run 8 fuse success: `evidence/pre-efi/L0000008.LOG`
- Run 7 preflight/die failure: `evidence/pre-efi/L0000007.LOG`
- Post-FLR readback: `evidence/mmio/post-v8-afterflr-fuses.json`
- FLR recovery: `evidence/flr/flr-20261227-103912.log`
- Functional verification: `evidence/post-unlock/verify-script-run.txt`
- CUDA SM count: `evidence/post-unlock/cuda-device.json`

See `docs/RESULTS.md` for the final state and `worklog.md` is not included raw
because it contains local notes; this is the cleaned technical summary.
