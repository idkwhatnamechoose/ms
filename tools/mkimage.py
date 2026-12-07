#!/usr/bin/env python3
"""Package the MYSCREEN boot sector and kernel into a 1.44 MB floppy image."""

from __future__ import annotations

import argparse
from pathlib import Path

SECTOR_SIZE = 512
FLOPPY_SECTORS = 2880
FLOPPY_SIZE = SECTOR_SIZE * FLOPPY_SECTORS
KERNEL_LOAD_SECTORS = 64
MAX_KERNEL_SIZE = SECTOR_SIZE * KERNEL_LOAD_SECTORS


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("boot", type=Path, help="compiled 512-byte boot sector")
    parser.add_argument("kernel", type=Path, help="compiled flat kernel binary")
    parser.add_argument("image", type=Path, help="output raw floppy image")
    args = parser.parse_args()

    boot = args.boot.read_bytes()
    kernel = args.kernel.read_bytes()

    if len(boot) != SECTOR_SIZE:
        raise SystemExit(f"boot sector must be exactly {SECTOR_SIZE} bytes; got {len(boot)}")
    if boot[510:512] != b"\x55\xaa":
        raise SystemExit("boot sector is missing the BIOS 0x55AA signature")
    if not kernel:
        raise SystemExit("kernel binary is empty")
    if len(kernel) > MAX_KERNEL_SIZE:
        raise SystemExit(
            f"kernel is {len(kernel)} bytes; bootloader can load at most "
            f"{MAX_KERNEL_SIZE} bytes ({KERNEL_LOAD_SECTORS} sectors)"
        )

    args.image.parent.mkdir(parents=True, exist_ok=True)
    with args.image.open("wb") as image:
        image.write(boot)
        image.write(kernel)
        image.truncate(FLOPPY_SIZE)

    print(
        f"Created {args.image} ({FLOPPY_SIZE} bytes, 1.44 MB floppy); "
        f"kernel: {len(kernel)} bytes"
    )


if __name__ == "__main__":
    main()
