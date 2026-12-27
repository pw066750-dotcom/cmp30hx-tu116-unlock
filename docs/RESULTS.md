# Results — 2026-12-27

## Test system

| | |
|---|---|
| GPU | ASUS CMP 30HX, TU116-100-A1, `10de:2189`, subsystem `1043:8805`, 6 GiB |
| VBIOS | `90.16.58.00.21` (original dump saved with NVFlash 5.867) |
| Host | MSI H81M-E33 (MS-7817), BIOS V6.8, Intel i5-4590 |
| OS / driver | Windows 11 26300, RainCandy 621.51 (`32.0.16.2151`, `oem9.inf`) |
| Display | Intel HD Graphics 4600 / virtual display; NVIDIA display engine not unlocked |

## Fuse-shadow readback (after v8 EFI + runtime FLR)

Source: [`evidence/mmio/post-v8-afterflr-fuses.json`](../evidence/mmio/post-v8-afterflr-fuses.json)

| BAR0 offset | Before | After | Meaning |
|---|---:|---:|---|
| `0x021378` `OPT_NVDEC_DISABLE` | `0x7` | **`0x0`** | NVDEC enable bit |
| `0x021c24` `STATUS_OPT_NVDEC` | `0x7` | **`0x6`** | matches retail GTX 1660 SUPER |
| `0x021414` `OPT_NVENC_DISABLE` | `0x3` | **`0x0`** | NVENC enable bit |
| `0x021d68` `STATUS_OPT_NVENC` | `0x3` | **`0x2`** | matches retail GTX 1660 SUPER |
| `0x021274` (named by reporter, function unidentified) | `0xa` | **`0x0`** | cleared per NVIDIA-patcher #638 |
| `0x021760` `OPT_TPC_GPC0_DISABLE` | `0x1` | **`0x0`** | TPC0 enabled |
| `0x021c38` `STATUS_OPT_TPC_GPC0` | `0x31` | **`0x30`** | 4 TPC in GPC0 |
| `0x021764/68` `OPT_TPC_GPC1/2_DISABLE` | `0/0` | `0/0` | unchanged |
| `0x021168` `OPT_SM_TTU_EN` | `0` | `1` | written by fuse stage |
| `0x0217d4..ec` `OPT_SM_SPEED_SELECT_*` | `6` | `0` | written by fuse stage |
| `0x021250` `OPT_DISABLE_GEN3_SPEED` | `1` | `0` | Gen3 capability un-gated |
| `0x02157c` `OPT_PCIE_BOOT_GEN23_DISABLE` | `1` | `0` | Gen3 capability un-gated |
| `0x021580` `OPT_PCIE_BOOT_GEN3_DISABLE` | `1` | `0` | Gen3 capability un-gated |
| `0x02137c` `OPT_DISPLAY_DISABLE` | `1` | `1` | **display not unlocked** |
| `0x02124c` `OPT_DISPLAY_DISABLE_CP` | `1` | `1` | unchanged |
| `0x0215d8` `OPT_DISPLAY_DEFECTIVE` | `1` | `1` | unchanged |
| `0x021804` `OPT_CTRL_OPT_DISPLAY` | `1` | `1` | unchanged |

The values survive **runtime PCIe FLR** while the Windows driver is recovered;
they revert to stock on a full reboot / power cycle.

## EFI transaction

Source: [`evidence/pre-efi/L0000008.LOG`](../evidence/pre-efi/L0000008.LOG)

```text
FUSE_SHADOWS restored=8 en=1 g3=0 g23=0 bg3=0 ttu=1 ss_or=0 tpc_unlk=1 sms=24 devid_swap=false devid=2189 priv_sec=1 gsp_dbg=1 scp_sec2=00000002 scp_gsp=00000002 wdata=0
FUSE_GATE DEBUGCTRL_PLM ... before=ffffff8f post=ffffffff ... status=RestoredPartial
FUSE_GATE FLOORSWEEP_PLM ... before=ffffff8f post=ffffffff ... status=RestoredPartial
FUSE_GATE XVE_B_PLM ... before=ffffff8f post=ffffffff ... status=RestoredPartial
FUSE_GATE XP3G_PLM0 ... before=ffffff8f post=ffffffff ... status=RestoredPartial
CMPUNLOCKER-FUSE: RESULT Ok(()) LCAP=00453d03 LCAP2=0000000e VSEC=00001801 XP0=00000000 gpu_tls=true port_tls=false
CMPUNLOCKER: HANDOFF_READY Full
```

The preceding Booter transaction was already green:

```text
FWSEC_COMPLETION CPUCTL=00000010 waited_us=99000 registers=Some(... wpr2_lo: 017fe000, wpr2_hi: 017fee00)
BOOTER_WAIT ... waited_us=33000 polls=33 first_halt_us=Some(33000) saw_running=true
CMPUNLOCKER: TRANSACTION Ready failed_at=None result=Ok(())
```

## Functional verification

`scripts/verify_video_unlock.ps1` 9/9 passed on 2026-12-27 10:56
([output](../evidence/post-unlock/verify-script-run.txt),
[individual logs](../evidence/post-unlock/verify-20261227-105638)):

| Test | Result |
|---|---|
| CUDA `MULTIPROCESSOR_COUNT` | **24** (was 22) |
| D3D11VA H.264 / HEVC / VP9 | 60 frames each, exit 0, `Using device 10de:2189` |
| CUDA NVDEC H.264 / HEVC / VP9 | `format supported: yes` for all three |
| `h264_nvenc` / `hevc_nvenc` | 30 frames encoded, exit 0 |
| PCIe Gen2 after `gen2_30hx.ps1 -Apply` | vgabench H2D 5.65 / D2H 5.92 GB/s |
| GPU Engine `videoencode` during a real NVENC job | 17%–43%; 174 MiB VRAM used, idle 0 |

Notes:

- The reported Card name remains `NVIDIA CMP 30HX (RainCandy Technology)`.
  We did not spoof a retail SKU.
- Under D3D11VA, FFmpeg selects the NVIDIA adapter by `-hwaccel_device 1`;
  the Windows desktop is still on the Intel iGPU. Idle `nvidia-smi` values of
  0 MiB / 0% are normal and are not a lock indicator.
- `nvidia-smi`'s `pcie.link.gen.current` can stay stale at 1; the raw PCIe
  config readback and vgabench throughput (2.4→5.7 GB/s) are the evidence.
  `gen2_30hx.ps1` verified `LnkSta` after retrain.

## Still not achieved

1. **Display output.** `OPT_DISPLAY_DISABLE=1` and PDISP/display were not
   touched. The system still drives the screen from the Intel iGPU. DP and
   DVI connectors are physically present on the card but not enabled.
2. **Gen3 link.** The H81M-E33 root port advertises Gen2 max
   (`LnkCap=0x0261AD02`, `Host Max=2`); the fuse stage's Gen3 capability
   readback is `LCAP=00453d03`, but the host cannot train Gen3. This requires
   a different motherboard/BIOS.
3. **Automatic replay.** Currently every boot needs the EFI, then Code 43
   recovery via FLR, then Gen2 runtime re-apply. Turning that into a
   repeatable automatic sequence (or an EFI-side post-booter FLR) is pending.
