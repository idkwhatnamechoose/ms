#!/usr/bin/env python3
"""Build a bootable 1.44 MB FAT12 floppy image for MYSCREEN OS."""

from __future__ import annotations

import argparse
from pathlib import Path

SECTOR_SIZE = 512
FLOPPY_SECTORS = 2880
FLOPPY_SIZE = SECTOR_SIZE * FLOPPY_SECTORS
RESERVED_SECTORS = 65  # boot sector plus 64 sectors reserved for the kernel
KERNEL_LOAD_SECTORS = RESERVED_SECTORS - 1
FAT_COUNT = 2
FAT_SECTORS = 9
ROOT_ENTRIES = 224
ROOT_SECTORS = (ROOT_ENTRIES * 32 + SECTOR_SIZE - 1) // SECTOR_SIZE
FAT1_LBA = RESERVED_SECTORS
FAT2_LBA = FAT1_LBA + FAT_SECTORS
ROOT_LBA = FAT2_LBA + FAT_SECTORS
DATA_LBA = ROOT_LBA + ROOT_SECTORS
MAX_KERNEL_SIZE = KERNEL_LOAD_SECTORS * SECTOR_SIZE


def u16(data: bytes, offset: int) -> int:
    return int.from_bytes(data[offset : offset + 2], "little")


def check_bpb(boot: bytes) -> None:
    expected = {
        "bytes per sector": (u16(boot, 11), SECTOR_SIZE),
        "reserved sectors": (u16(boot, 14), RESERVED_SECTORS),
        "FAT count": (boot[16], FAT_COUNT),
        "root entries": (u16(boot, 17), ROOT_ENTRIES),
        "total sectors": (u16(boot, 19), FLOPPY_SECTORS),
        "sectors per FAT": (u16(boot, 22), FAT_SECTORS),
        "sectors per track": (u16(boot, 24), 18),
        "heads": (u16(boot, 26), 2),
    }
    for field, (actual, wanted) in expected.items():
        if actual != wanted:
            raise SystemExit(f"invalid FAT12 BPB {field}: expected {wanted}, got {actual}")
    if boot[13] != 1 or boot[21] != 0xF0 or boot[54:62] != b"FAT12   ":
        raise SystemExit("boot sector does not describe the expected FAT12 floppy")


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
    check_bpb(boot)
    if not kernel:
        raise SystemExit("kernel binary is empty")
    if len(kernel) > MAX_KERNEL_SIZE:
        raise SystemExit(
            f"kernel is {len(kernel)} bytes; bootloader can load at most "
            f"{MAX_KERNEL_SIZE} bytes ({KERNEL_LOAD_SECTORS} sectors)"
        )

    image = bytearray(FLOPPY_SIZE)
    image[:SECTOR_SIZE] = boot
    image[SECTOR_SIZE : SECTOR_SIZE + len(kernel)] = kernel

    # FAT12 reserved entries: cluster 0 carries the media descriptor and
    # cluster 1 is marked end-of-chain. The root directory starts empty.
    fat = bytearray(FAT_SECTORS * SECTOR_SIZE)
    fat[:3] = bytes((boot[21], 0xFF, 0xFF))
    fat1_offset = FAT1_LBA * SECTOR_SIZE
    fat2_offset = FAT2_LBA * SECTOR_SIZE
    image[fat1_offset : fat1_offset + len(fat)] = fat
    image[fat2_offset : fat2_offset + len(fat)] = fat

    args.image.parent.mkdir(parents=True, exist_ok=True)
    args.image.write_bytes(image)
    print(
        f"Created {args.image} ({FLOPPY_SIZE} bytes, FAT12 floppy); "
        f"kernel: {len(kernel)} bytes, data starts at LBA {DATA_LBA}"
    )


if __name__ == "__main__":
    main()
