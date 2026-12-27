# Building the TU116 experimental EFI

This directory contains a source patch and asset-extraction helpers. **No
NVIDIA firmware binaries are included**: FWSEC comes from your own CMP 30HX
VBIOS; the TU116 Booter comes from nv-uefi-unlocker's `booter_load_tu11x.bin`;
the V67 write payload is generated locally with `falcgen`.

The test build used Rust 1.101.0 and the `stable-x86_64-pc-windows-gnu`
toolchain (target `x86_64-unknown-uefi`).

## 1. Base source and patch

```powershell
git clone https://github.com/Cyridd/cmpunlocker.git
cd cmpunlocker
git checkout dcdf63d9bce3000fe796f1b6d14155a44da5049d
git apply <path-to-this-repo>\efi\cmpunlocker-tu116.patch
```

The patch applies to upstream `Cyridd/cmpunlocker` as of 2026-12-26. It adapts
the CMP 40HX/TU106 EFI to TU116:

- accepts PCI ID `10de:2189` alongside `10de:1f0b`;
- TU116 FWSEC (from the board VBIOS) and TU116 Booter image (`0xe600`,
  secure IMEM boundary `0x8400`, PATCH_LOC `0x8600`, SIG_PROD `b0884011...`);
- 6 GiB WprMetadata / FRTS window (`0x17fe00000`) instead of 8 GiB;
- TU116 die `0x168` in the fuse-stage `bar_ready` check;
- a TU116 four-gate payload (already containing the four gate writes) is used
  instead of rewriting the payload with the 40HX gate template;
- `OPT_NVDEC_DISABLE`, `OPT_NVENC_DISABLE`, and `0x21274` are cleared in the
  full fuse-shadow stage, alongside the existing TPC0/Gen3/speed-select
  changes;
- a new `app/src/flr.rs` performs a best-effort post-fuse PCIe FLR after all
  BAR0 work and before the Windows handoff. It walks the PCIe capability list,
  checks `DevCap` bit28, clears BME, waits Transactions Pending, writes
  `DevCtl` bit15, waits 100 ms, restores BAR/config, and verifies the readback.
  On any FLR error the handoff still proceeds; the Windows startup task can
  fall back to its runtime FLR.

## 2. Prepare the three binary inputs in `windows/tools/unlock40x/`

### FWSEC: from your own VBIOS

Dump the VBIOS (e.g. `nvflash --save backup.rom`), then:

```powershell
python extract_fwsec.py backup.rom out
Copy-Item out\fwsec_50hx_prod.bin cmpunlocker\windows\tools\unlock40x\fwsec_40hx_prod.bin
```

`extract_fwsec.py` comes from chenxluo/tu102-22g-uefi-unlock (MIT; see
`licenses/`). The legacy filename `fwsec_50hx_prod.bin` and target name
`fwsec_40hx_prod.bin` are kept for upstream compatibility only; both are the
TU116 FWSEC in this build. On the test card VBIOS `90.16.58.00.21` it is
40,432 bytes, SHA-256
`f63a4c7bc41b197962b92855d871a1a1723ef37410582e5579504ed1df00727b`.

### TU116 Booter: from nv-uefi-unlocker

1. Download `nv-uefi-unlocker-v2.3.0-rc5.zip` from
   <https://github.com/physicsdolphin/nv-uefi-unlocker/releases/tag/v2.3.0-rc5>
   and run its `make-usbroot.ps1 -Family 16` (this also downloads the pinned
   NVIDIA source packages). It produces `booter_load_tu11x.bin` (58,968 B).
2. Run:

```powershell
python extract_booter_from_btl1.py <path>\booter_load_tu11x.bin cmpunlocker\windows\tools\unlock40x
```

This writes `booter_ucode_prod.bin` (58,880 B, SHA-256
`be0e00ca9379023438ad6466d9d9f38b2c97f694d54d154553e46479edc96af0`). The
script also writes the 16-byte `SIG_PROD` (`b0884011fcd42d94a9817d5974f20c21`)
which the patched `prepare_assets.py` applies at `0x8600`.

### V67 four-gate payload

Download `falcgen-x86_64-windows-0.3.3.exe` from the v2.3.0-rc1 release:
<https://github.com/physicsdolphin/nv-uefi-unlocker/releases/tag/v2.3.0-rc1>
(SHA-256 `c2cd7532c070a346370d2c5877f9e08c68af4c27ca619c2ed5b814a4a870d184`).
Generate the exact gate payload:

```powershell
falcgen-x86_64-windows-0.3.3.exe synth --family tu11x --gate four-d27 `
  --writes 0x210e0=0xffffffff,0x210dc=0xffffffff,0x88ab4=0xffffffff,0x8e1b0=0xffffffff `
  --out cmpunlocker\windows\tools\unlock40x\v67_payload.bin
```

This payload opens `DEBUGCTRL_PLM`, `FLOORSWEEP_PLM`, `XVE_B_PLM`, and
`XP3G_PLM`. It must be 64,000 B with SHA-256
`56e5addb843e5562db9fa7b6dade7b2badea08b4d03822bccabcd09c26ced9d8`.

## 3. Build

```powershell
cd cmpunlocker\windows\efi-rust
$env:PYTHON = "python"
rustup toolchain install stable-x86_64-pc-windows-gnu --profile minimal --target x86_64-unknown-uefi
$env:RUSTUP_TOOLCHAIN = "stable-x86_64-pc-windows-gnu"
cargo fetch --locked --target x86_64-unknown-uefi
cargo build --locked --offline --release --target x86_64-unknown-uefi `
  -p cmp40-efi --features unlock --bin cmp40-unlock-full
```

Output: `target/x86_64-unknown-uefi/release/cmp40-unlock-full.efi`.
Our v9 test artifact was 514,560 B, SHA-256
`F8C7CAD25082D95B62B83E7CC3866AF897922C7F38D11FBE67DCA4C092A380ED`
(build may differ with other Rust toolchains).

## 4. Boot and recover

See [../README.md](../README.md). Expected sequence on the test machine:

1. one-shot BootNext → EFI → FWSEC → TU116 Booter → fuse stage:
   `CMPUNLOCKER-FUSE: RESULT Ok(())` (see `evidence/pre-efi/L0000013.LOG`);
2. post-fuse FLR: `CMPUNLOCKER-FLR: RESULT Ok id=218910de cmd=0002 devctl=2900
   mismatches=0`, then `HANDOFF_READY Full`;
3. Windows starts with `Status=OK` and no Code 43; the startup task sees
   `nvidia-smi already ready`, reapplies Gen2 and re-arms BootNext for the next
   boot (`scripts/bootnext_arm.py`);
4. fallback only: if the device is Code 43, `scripts\flr_30hx.ps1 -Apply
   -RestartPnp` → `Status OK`; `scripts\gen2_30hx.ps1 -Apply` → Gen2 x16;
5. `scripts\verify_video_unlock.ps1` → 9/9 pass.

This MSI H81M-E33 V6.8 firmware rewrites BootOrder after a BootNext boot, so do
**not** rely on a fixed BootOrder-first EFI slot. Install the SYSTEM startup
task (`scripts\install_gen2_task.ps1`) and let `bootnext_arm.py` re-arm a
one-shot `BootNext=Boot0004` after every successful boot. If the EFI hangs,
BootNext was consumed; power-cycle and press F11 to choose **Windows Boot
Manager** (or clear BootNext with `uefi_boot_helper.py --cancel-next`). Keep the
ESP original `bootmgfw`, BCD and VBIOS backups.
