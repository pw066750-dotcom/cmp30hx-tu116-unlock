# Results — 2026-12-27

## Test system

| | |
|---|---|
| GPU | ASUS CMP 30HX, TU116-100-A1, `10de:2189`, subsystem `1043:8805`, 6 GiB |
| VBIOS | `90.16.58.00.21` (original dump saved with NVFlash 5.867) |
| Host | MSI H81M-E33 (MS-7817), BIOS V6.8, Intel i5-4590 |
| OS / driver | Windows 11 26300, RainCandy 621.51 (`32.0.16.2151`, `oem9.inf`) |
| Display | Intel HD Graphics 4600 composition; 2560×1440. NVIDIA display engine not unlocked |

## Fuse-shadow readback (v9 EFI + EFI-side FLR)

Source: [`evidence/mmio/post-v9-afterflr-fuses.json`](../evidence/mmio/post-v9-afterflr-fuses.json)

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

The values survive both the EFI-side post-fuse FLR and the fallback Windows
runtime FLR. They revert to stock on a full reboot; the boot chain replays them
automatically.

## EFI transaction including v9 post-fuse FLR

Source: [`evidence/pre-efi/L0000013.LOG`](../evidence/pre-efi/L0000013.LOG)

```text
CMPUNLOCKER: BEGIN Full; FLR=post-fuse
FUSE_SHADOWS restored=8 en=1 g3=0 g23=0 bg3=0 ttu=1 ss_or=0 tpc_unlk=1 sms=24 devid_swap=false devid=2189 priv_sec=1 gsp_dbg=1 scp_sec2=00000002 scp_gsp=00000002 wdata=0
FUSE_GATE DEBUGCTRL_PLM ... before=ffffff8f post=ffffffff ... status=RestoredPartial
FUSE_GATE FLOORSWEEP_PLM ... before=ffffff8f post=ffffffff ... status=RestoredPartial
FUSE_GATE XVE_B_PLM ... before=ffffff8f post=ffffffff ... status=RestoredPartial
FUSE_GATE XP3G_PLM0 ... before=ffffff8f post=ffffffff ... status=RestoredPartial
CMPUNLOCKER-FUSE: RESULT Ok(()) LCAP=00453d03 LCAP2=0000000e VSEC=00001801 XP0=00000000 gpu_tls=true port_tls=false
CMPUNLOCKER-FLR: BEGIN devcap=112c8de1 pcie_cap=78 devctl=2900 id=218910de
CMPUNLOCKER-FLR: STEP1 BME clear cmd=0006->0002
CMPUNLOCKER-FLR: STEP2 triggered DevCtl.FLR=1; 100ms silence
CMPUNLOCKER-FLR: RESULT Ok id=218910de cmd=0002 devctl=2900 mismatches=0
CMPUNLOCKER-FLR: POST_FUSE Ok (Windows startup FLR remains fallback)
CMPUNLOCKER: HANDOFF_READY Full
```

`flr.rs` locates the PCIe cap by walking the capability list (not a fixed
`0x78`), verifies `DevCap` bit 28, clears BME, waits for Transactions Pending,
sets DevCtl bit 15, keeps 100 ms silence, restores BAR/config, and checks
identity/DevCtl/config readback. It is **fail-open**: an FLR error is logged
but does not stop the handoff, so the original Windows runtime-FLR path can
still recover.

The preceding Booter/fuse transaction:

```text
FWSEC_COMPLETION CPUCTL=00000010 waited_us=99000 registers=Some(... wpr2_lo: 017fe000, wpr2_hi: 017fee00)
BOOTER_WAIT ... waited_us=33000 polls=33 first_halt_us=Some(33000) saw_running=true
CMPUNLOCKER: TRANSACTION Ready failed_at=None result=Ok(())
```

## Per-boot automation

Firmware on this H81 board rewrites `BootOrder` after a `BootNext` boot, so a
fixed BootOrder-first EFI slot is not reliable. The SYSTEM startup task instead
re-arms `BootNext` on every successful boot:

1. `bootnext_arm.py` removes Boot0004 from `BootOrder` and writes
   `BootNext=Boot0004` (the EFI stays out of the normal boot order).
2. Next boot: firmware runs `\EFI\30HX\BOOTX64.EFI` once.
3. v9 EFI unlocks + FLRs, then hands off Windows. No Code 43.
4. At startup the task sees `nvidia-smi` already ready, skips runtime FLR,
   re-applies Gen2, re-arms BootNext for the following boot.
5. `gen2_autostart.ps1` only restarts Wallpaper Engine in the fallback Code 43
   path. In the EFI-FLR path it is left alone and picks NVIDIA by itself.

Verified across consecutive reboots (`BootCurrent=4`; `BootNext=4` rearmed;
`BootOrder` returned to the normal Windows order):

```text
evidence/automation/unlock-autostart.log
 12:17:06 nvidia-smi already ready at startup (no FLR needed)
 12:17:13 EFI-side FLR path: driver was ready early; skipping Wallpaper Engine restart
 12:17:14 BootNext re-arm exit code = 0
```

## Functional verification

`scripts/verify_video_unlock.ps1` passed 9/9 on 2026-12-27 12:19
([output](../evidence/post-unlock/verify-autoarm-loop.txt),
[individual logs](../evidence/post-unlock/verify-20261227-121952)):

| Test | Result |
|---|---|
| CUDA `MULTIPROCESSOR_COUNT` | **24** (was 22) |
| D3D11VA H.264 / HEVC / VP9 | 60 frames each, exit 0, `Using device 10de:2189` |
| CUDA NVDEC H.264 / HEVC / VP9 | `format supported: yes` for all three |
| `h264_nvenc` / `hevc_nvenc` | 30 frames encoded, exit 0 |
| PCIe Gen2 after `gen2_30hx.ps1 -Apply` | vgabench H2D 5.65 / D2H 5.92 GB/s |
| GPU Engine `videoencode` during a real NVENC job | 17%–43%; 174 MiB VRAM used |

Live player checks:

- **PotPlayer** (set to Windows high-performance GPU) playing a 720p HEVC clip:
  NVIDIA GPU Engine `engtype_videodecode` 2.3%; `nvidia-smi` Decoder 1–2%,
  GPU 10–11%, memory 703 MiB; process listed by `nvidia-smi --query-compute-apps`.
  See [`potplayer-gpu-check-113820.txt`](../evidence/post-unlock/potplayer-gpu-check-113820.txt).
  The low Decoder % is expected: the clip is 720p29 at ~0.95 Mbps.
- **Wallpaper Engine** after EFI-FLR boot: PID starts before the startup task,
  is not restarted, and gets engine entries on the NVIDIA LUID
  (`0001061c` at the time of check) plus `nvidia-smi` memory ~707 MiB.
- Windows desktop/DWM remains composed on the Intel iGPU because DP/DVI output
  is not unlocked. A per-app high-performance preference (PotPlayer, Wallpaper
  Engine) works; apps without it may stay on Intel. This is a display-path
  limitation, not missing NVDEC/NVENC support.

## Still not achieved

1. **Display output.** `OPT_DISPLAY_DISABLE=1` and PDISP/display were not
   touched. The system still drives the screen from the Intel iGPU. DP and
   DVI connectors are physically present but not enabled.
2. **Gen3 link.** The H81M-E33 root port advertises Gen2 max
   (`LnkCap=0x0261AD02`, `Host Max=2`); the fuse stage's Gen3 capability
   readback is `LCAP=00453d03`, but the host cannot train Gen3.
3. **Sleep/hibernate and multi-day stability** were not systematically tested.
   All unlock state is volatile; a reboot replays the EFI path only because
   the startup task re-arms BootNext.

## Notes

- Card name remains `NVIDIA CMP 30HX (RainCandy Technology)`; no retail SKU
  spoofing.
- `nvidia-smi`'s `pcie.link.gen.current` can stay stale at 1; raw PCIe config
  readback and vgabench throughput are the evidence for Gen2.
- `nvidia-smi --query-compute-apps` can list WDDM graphics apps too; use the
  GPU Engine LUID entries and process-specific engine names when strict
  attribution is needed.
