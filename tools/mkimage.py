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
MAX_COM_SIZE = 0xF000  # leave room for the COM program's stack in its 64 KiB segment
MAX_CLUSTER = 2 + (FLOPPY_SECTORS - DATA_LBA) - 1
VALID_NAME_CHARS = set("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")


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


def fat83_name(path: Path) -> bytes:
    """Convert a program path's basename to the shell's supported 8.3 form."""
    try:
        path.name.encode("ascii")
    except UnicodeEncodeError as error:
        raise SystemExit(f"program filename must be ASCII: {path.name}") from error
    name = path.name.upper()
    if name.count(".") != 1:
        raise SystemExit(f"program must have a DOS 8.3 .COM name: {path.name}")
    base, extension = name.rsplit(".", 1)
    if (
        not base
        or len(base) > 8
        or extension != "COM"
        or any(character not in VALID_NAME_CHARS for character in base)
    ):
        raise SystemExit(f"program must have a valid DOS 8.3 .COM name: {path.name}")
    try:
        return base.ljust(8).encode("ascii") + b"COM"
    except UnicodeEncodeError as error:
        raise SystemExit(f"program filename must be ASCII: {path.name}") from error


def set_fat12_entry(fat: bytearray, cluster: int, value: int) -> None:
    offset = cluster + cluster // 2
    packed = int.from_bytes(fat[offset : offset + 2], "little")
    if cluster & 1:
        packed = (packed & 0x000F) | ((value & 0x0FFF) << 4)
    else:
        packed = (packed & 0xF000) | (value & 0x0FFF)
    fat[offset : offset + 2] = packed.to_bytes(2, "little")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("boot", type=Path, help="compiled 512-byte boot sector")
    parser.add_argument("kernel", type=Path, help="compiled flat kernel binary")
    parser.add_argument("image", type=Path, help="output raw floppy image")
    parser.add_argument(
        "--program",
        type=Path,
        action="append",
        default=[],
        help="add a 16-bit .COM program to the FAT12 root (may be repeated)",
    )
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

    programs: list[tuple[bytes, bytes]] = []
    seen_names: set[bytes] = set()
    required_clusters = 0
    for program_path in args.program:
        name = fat83_name(program_path)
        if name in seen_names:
            raise SystemExit(f"duplicate program name in root directory: {program_path.name}")
        seen_names.add(name)
        program = program_path.read_bytes()
        if not program:
            raise SystemExit(f"COM program is empty: {program_path}")
        if len(program) > MAX_COM_SIZE:
            raise SystemExit(
                f"COM program is {len(program)} bytes; MYSCREEN supports at most "
                f"{MAX_COM_SIZE} bytes to reserve stack space"
            )
        programs.append((name, program))
        required_clusters += (len(program) + SECTOR_SIZE - 1) // SECTOR_SIZE

    if len(programs) > ROOT_ENTRIES:
        raise SystemExit(f"root directory can hold at most {ROOT_ENTRIES} entries")
    if required_clusters > FLOPPY_SECTORS - DATA_LBA:
        raise SystemExit("COM programs do not fit in the floppy data area")

    image = bytearray(FLOPPY_SIZE)
    image[:SECTOR_SIZE] = boot
    image[SECTOR_SIZE : SECTOR_SIZE + len(kernel)] = kernel

    # FAT12 reserved entries: cluster 0 carries the media descriptor and
    # cluster 1 is marked end-of-chain. Programs are linked in command order.
    fat = bytearray(FAT_SECTORS * SECTOR_SIZE)
    fat[:3] = bytes((boot[21], 0xFF, 0xFF))
    root_offset = ROOT_LBA * SECTOR_SIZE
    next_cluster = 2
    for index, (name, program) in enumerate(programs):
        cluster_count = (len(program) + SECTOR_SIZE - 1) // SECTOR_SIZE
        first_cluster = next_cluster
        if first_cluster + cluster_count - 1 > MAX_CLUSTER:
            raise SystemExit("COM programs do not fit in the FAT12 cluster range")

        for cluster_index in range(cluster_count):
            cluster = next_cluster + cluster_index
            next_value = cluster + 1 if cluster_index + 1 < cluster_count else 0x0FFF
            set_fat12_entry(fat, cluster, next_value)
            data_start = cluster_index * SECTOR_SIZE
            chunk = program[data_start : data_start + SECTOR_SIZE]
            sector_offset = (DATA_LBA + cluster - 2) * SECTOR_SIZE
            image[sector_offset : sector_offset + SECTOR_SIZE] = chunk.ljust(
                SECTOR_SIZE, b"\0"
            )

        entry = bytearray(32)
        entry[:11] = name
        entry[11] = 0x20  # archive attribute
        entry[24:26] = (0x0021).to_bytes(2, "little")  # 1980-01-01
        entry[26:28] = first_cluster.to_bytes(2, "little")
        entry[28:32] = len(program).to_bytes(4, "little")
        entry_offset = root_offset + index * 32
        image[entry_offset : entry_offset + 32] = entry
        next_cluster += cluster_count

    fat1_offset = FAT1_LBA * SECTOR_SIZE
    fat2_offset = FAT2_LBA * SECTOR_SIZE
    image[fat1_offset : fat1_offset + len(fat)] = fat
    image[fat2_offset : fat2_offset + len(fat)] = fat

    args.image.parent.mkdir(parents=True, exist_ok=True)
    args.image.write_bytes(image)
    print(
        f"Created {args.image} ({FLOPPY_SIZE} bytes, FAT12 floppy); "
        f"kernel: {len(kernel)} bytes, {len(programs)} COM program(s), "
        f"data starts at LBA {DATA_LBA}"
    )


if __name__ == "__main__":
    main()
