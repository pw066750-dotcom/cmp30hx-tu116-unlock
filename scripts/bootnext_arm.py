#!/usr/bin/env python3
"""Arm the 30HX TU116 EFI as a one-shot BootNext entry for the next reboot.

The test firmware (MSI H81M-E33 V6.8) rewrites BootOrder after a BootNext
boot, so a static BootOrder-first entry does not stay first. This script is
called by the SYSTEM startup task at the end of a successful boot:
  - remove our EFI slot from BootOrder (restore the normal Windows order)
  - ensure Boot0004 points at \\EFI\\30HX\\BOOTX64.EFI
  - set BootNext = Boot0004
The firmware consumes BootNext once; the task re-arms it next boot.
Firmware fallback: if the EFI ever hangs, power-cycle onto Windows Boot
Manager (F11) and run `python scripts/uefi_boot_helper.py --cancel-next`.
"""
import struct
import sys
from pathlib import Path

_here = Path(__file__).resolve().parent
sys.path.insert(0, str(_here))
sys.path.insert(0, str(_here.parent / "tools"))
import uefi_boot_helper as h  # noqa: E402

SLOT = 4
DESC = "30HX TU116 FullFuse+Video v9+EFI-FLR"
EFI_PATH = r"\EFI\30HX\BOOTX64.EFI"


def main() -> int:
    h.enable_sysenv_priv()
    order_raw = h.read_var("BootOrder")
    order = list(struct.unpack(f"<{len(order_raw) // 2}H", order_raw)) if order_raw else []

    entry = h.read_var(f"Boot{SLOT:04X}")
    if entry is None:
        node = h.find_esp_hd_node()
        entry = h.build_load_option(node, DESC, EFI_PATH)
        h.write_var(f"Boot{SLOT:04X}", entry)
        action = "created"
    else:
        _, desc, _ = h.parse_load_option(entry)
        if "30HX TU116" not in desc:
            raise RuntimeError(
                f"Boot{SLOT:04X} has unexpected description {desc!r}; refusing to reuse it"
            )
        action = "reused"

    # Remove our slot (and any other stale 30HX slot) from BootOrder.
    ours = {SLOT}
    for i in range(16):
        raw = h.read_var(f"Boot{i:04X}")
        if raw is not None:
            try:
                _, d, _ = h.parse_load_option(raw)
                if "30HX TU116" in d:
                    ours.add(i)
            except Exception:
                pass
    new_order = [x for x in order if x not in ours]
    if new_order != order:
        h.write_var("BootOrder", struct.pack(f"<{len(new_order)}H", *new_order))

    h.write_var("BootNext", struct.pack("<H", SLOT))
    # Readback assertions: the variables are what we think they are.
    bn = h.read_var("BootNext")
    if bn is None or len(bn) != 2 or struct.unpack("<H", bn)[0] != SLOT:
        raise RuntimeError("BootNext readback failed")
    bo2 = h.read_var("BootOrder")
    order2 = list(struct.unpack(f"<{len(bo2) // 2}H", bo2)) if bo2 else []
    if SLOT in order2:
        raise RuntimeError(f"Boot{SLOT:04X} is still in BootOrder after cleanup")
    print(
        f"ARMED BootNext=Boot{SLOT:04X} ({action}); "
        f"BootOrder={'/'.join(f'Boot{x:04X}' for x in order2)}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
