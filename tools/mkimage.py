#!/usr/bin/env python3
"""Build bootable MYSCREEN FAT12 A: or C: images with 8.3 files."""

from __future__ import annotations

import argparse
from dataclasses import dataclass
from pathlib import Path

SECTOR_SIZE = 512
RESERVED_SECTORS = 65
KERNEL_LOAD_SECTORS = RESERVED_SECTORS - 1
FAT_COUNT = 2
ROOT_ENTRIES = 224
MAX_KERNEL_SIZE = KERNEL_LOAD_SECTORS * SECTOR_SIZE
MAX_COM_SIZE = 0xF000
VALID_NAME_CHARS = set("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")


@dataclass(frozen=True)
class Volume:
    letter: str
    total_sectors: int
    sectors_per_cluster: int
    fat_sectors: int
    media_descriptor: int
    sectors_per_track: int
    heads: int

    @property
    def root_sectors(self) -> int:
        return (ROOT_ENTRIES * 32 + SECTOR_SIZE - 1) // SECTOR_SIZE

    @property
    def fat1_lba(self) -> int:
        return RESERVED_SECTORS

    @property
    def fat2_lba(self) -> int:
        return self.fat1_lba + self.fat_sectors

    @property
    def root_lba(self) -> int:
        return self.fat2_lba + self.fat_sectors

    @property
    def data_lba(self) -> int:
        return self.root_lba + self.root_sectors

    @property
    def cluster_count(self) -> int:
        return (self.total_sectors - self.data_lba) // self.sectors_per_cluster

    @property
    def max_cluster(self) -> int:
        return self.cluster_count + 1

    @property
    def cluster_bytes(self) -> int:
        return self.sectors_per_cluster * SECTOR_SIZE


VOLUMES = {
    "A": Volume("A", 2880, 1, 9, 0xF0, 18, 2),
    "C": Volume("C", 8192, 2, 12, 0xF8, 63, 16),
}


def u16(data: bytes | bytearray, offset: int) -> int:
    return int.from_bytes(data[offset : offset + 2], "little")


def check_bpb(boot: bytes, volume: Volume) -> None:
    expected = {
        "bytes per sector": (u16(boot, 11), SECTOR_SIZE),
        "sectors per cluster": (boot[13], volume.sectors_per_cluster),
        "reserved sectors": (u16(boot, 14), RESERVED_SECTORS),
        "FAT count": (boot[16], FAT_COUNT),
        "root entries": (u16(boot, 17), ROOT_ENTRIES),
        "total sectors": (u16(boot, 19), volume.total_sectors),
        "media descriptor": (boot[21], volume.media_descriptor),
        "sectors per FAT": (u16(boot, 22), volume.fat_sectors),
        "sectors per track": (u16(boot, 24), volume.sectors_per_track),
        "heads": (u16(boot, 26), volume.heads),
    }
    for field, (actual, wanted) in expected.items():
        if actual != wanted:
            raise SystemExit(
                f"invalid {volume.letter}: FAT12 BPB {field}: expected {wanted}, got {actual}"
            )
    if boot[54:62] != b"FAT12   ":
        raise SystemExit("boot sector does not describe a FAT12 volume")


def volume_boot_sector(template: bytes, volume: Volume) -> bytes:
    boot = bytearray(template)
    boot[13] = volume.sectors_per_cluster
    boot[17:19] = ROOT_ENTRIES.to_bytes(2, "little")
    boot[19:21] = volume.total_sectors.to_bytes(2, "little")
    boot[21] = volume.media_descriptor
    boot[22:24] = volume.fat_sectors.to_bytes(2, "little")
    boot[24:26] = volume.sectors_per_track.to_bytes(2, "little")
    boot[26:28] = volume.heads.to_bytes(2, "little")
    return bytes(boot)


def fat83_file_name(path: Path) -> bytes:
    """Convert a basename to an uppercase FAT 8.3 name."""
    try:
        path.name.encode("ascii")
    except UnicodeEncodeError as error:
        raise SystemExit(f"file name must be ASCII: {path.name}") from error
    name = path.name.upper()
    if name.count(".") != 1:
        raise SystemExit(f"file must have a valid DOS 8.3 name: {path.name}")
    base, extension = name.rsplit(".", 1)
    if (
        not 1 <= len(base) <= 8
        or not 1 <= len(extension) <= 3
        or any(character not in VALID_NAME_CHARS for character in base + extension)
    ):
        raise SystemExit(f"file must have a valid DOS 8.3 name: {path.name}")
    return base.ljust(8).encode("ascii") + extension.ljust(3).encode("ascii")


def fat83_name(path: Path) -> bytes:
    """Convert a program path's basename to the supported 8.3 .COM form."""
    name = fat83_file_name(path)
    if name[8:11] != b"COM":
        raise SystemExit(f"program must have a DOS 8.3 .COM name: {path.name}")
    return name


def set_fat12_entry(fat: bytearray, cluster: int, value: int) -> None:
    offset = cluster + cluster // 2
    packed = int.from_bytes(fat[offset : offset + 2], "little")
    if cluster & 1:
        packed = (packed & 0x000F) | ((value & 0x0FFF) << 4)
    else:
        packed = (packed & 0xF000) | (value & 0x0FFF)
    fat[offset : offset + 2] = packed.to_bytes(2, "little")


def build_image(
    boot_template: bytes,
    kernel: bytes,
    programs: list[tuple[bytes, bytes]],
    volume: Volume,
    files: list[tuple[bytes, bytes]] | None = None,
) -> bytearray:
    if len(boot_template) != SECTOR_SIZE:
        raise SystemExit(f"boot sector must be exactly {SECTOR_SIZE} bytes; got {len(boot_template)}")
    if boot_template[510:512] != b"\x55\xaa":
        raise SystemExit("boot sector is missing the BIOS 0x55AA signature")
    if not kernel:
        raise SystemExit("kernel binary is empty")
    if len(kernel) > MAX_KERNEL_SIZE:
        raise SystemExit(
            f"kernel is {len(kernel)} bytes; bootloader can load at most "
            f"{MAX_KERNEL_SIZE} bytes ({KERNEL_LOAD_SECTORS} sectors)"
        )
    if not 1 <= volume.sectors_per_cluster <= 8:
        raise SystemExit("unsupported sectors-per-cluster value")
    if not 1 <= volume.fat_sectors <= 0xFFFF:
        raise SystemExit("invalid sectors-per-FAT value")
    if volume.cluster_count > 4084:
        raise SystemExit(f"{volume.letter}: volume is too large for FAT12")
    fat_capacity = volume.fat_sectors * SECTOR_SIZE * 2 // 3
    if volume.cluster_count + 2 > fat_capacity:
        raise SystemExit(f"{volume.letter}: FAT is too small for the data area")

    boot = volume_boot_sector(boot_template, volume)
    check_bpb(boot, volume)
    all_files: list[tuple[bytes, bytes, bool]] = [
        (name, payload, True) for name, payload in programs
    ]
    all_files.extend((name, payload, False) for name, payload in (files or []))
    if len(all_files) > ROOT_ENTRIES:
        raise SystemExit(f"root directory can hold at most {ROOT_ENTRIES} entries")

    seen_names: set[bytes] = set()
    required_clusters = 0
    for name, payload, is_program in all_files:
        if name in seen_names:
            raise SystemExit(f"duplicate 8.3 file name in {volume.letter}: {name!r}")
        seen_names.add(name)
        if not payload:
            raise SystemExit(f"FAT12 file is empty: {name!r}")
        if is_program and len(payload) > MAX_COM_SIZE:
            raise SystemExit(
                f"COM program is {len(payload)} bytes; MYSCREEN supports at most "
                f"{MAX_COM_SIZE} bytes to reserve stack space"
            )
        required_clusters += (len(payload) + volume.cluster_bytes - 1) // volume.cluster_bytes

    if required_clusters > volume.cluster_count:
        raise SystemExit(f"files do not fit in the {volume.letter}: FAT12 data area")

    image = bytearray(volume.total_sectors * SECTOR_SIZE)
    image[:SECTOR_SIZE] = boot
    image[SECTOR_SIZE : SECTOR_SIZE + len(kernel)] = kernel
    fat = bytearray(volume.fat_sectors * SECTOR_SIZE)
    fat[:3] = bytes((volume.media_descriptor, 0xFF, 0xFF))
    root_offset = volume.root_lba * SECTOR_SIZE
    next_cluster = 2

    for index, (name, payload, _is_program) in enumerate(all_files):
        cluster_count = (len(payload) + volume.cluster_bytes - 1) // volume.cluster_bytes
        first_cluster = next_cluster
        if first_cluster + cluster_count - 1 > volume.max_cluster:
            raise SystemExit(f"files do not fit in the {volume.letter}: FAT12 cluster range")

        for cluster_index in range(cluster_count):
            cluster = next_cluster + cluster_index
            next_value = cluster + 1 if cluster_index + 1 < cluster_count else 0x0FFF
            set_fat12_entry(fat, cluster, next_value)
            data_start = cluster_index * volume.cluster_bytes
            chunk = payload[data_start : data_start + volume.cluster_bytes]
            sector_offset = (volume.data_lba + (cluster - 2) * volume.sectors_per_cluster) * SECTOR_SIZE
            image[sector_offset : sector_offset + volume.cluster_bytes] = chunk.ljust(
                volume.cluster_bytes, b"\0"
            )

        entry = bytearray(32)
        entry[:11] = name
        entry[11] = 0x20
        entry[24:26] = (0x0021).to_bytes(2, "little")
        entry[26:28] = first_cluster.to_bytes(2, "little")
        entry[28:32] = len(payload).to_bytes(4, "little")
        entry_offset = root_offset + index * 32
        image[entry_offset : entry_offset + 32] = entry
        next_cluster += cluster_count

    fat1_offset = volume.fat1_lba * SECTOR_SIZE
    fat2_offset = volume.fat2_lba * SECTOR_SIZE
    image[fat1_offset : fat1_offset + len(fat)] = fat
    image[fat2_offset : fat2_offset + len(fat)] = fat
    return image


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("boot", type=Path, help="compiled 512-byte boot sector")
    parser.add_argument("kernel", type=Path, help="compiled flat kernel binary")
    parser.add_argument("image", type=Path, help="output raw disk image")
    parser.add_argument(
        "--volume",
        choices=sorted(VOLUMES),
        default="A",
        help="volume format: A (floppy) or C (hard disk)",
    )
    parser.add_argument(
        "--program",
        type=Path,
        action="append",
        default=[],
        help="add a 16-bit .COM program to the FAT12 root (may be repeated)",
    )
    parser.add_argument(
        "--file",
        type=Path,
        action="append",
        default=[],
        help="add an arbitrary non-empty DOS 8.3 file to the FAT12 root",
    )
    args = parser.parse_args()

    boot_template = args.boot.read_bytes()
    kernel = args.kernel.read_bytes()
    programs = [(fat83_name(path), path.read_bytes()) for path in args.program]
    files = [(fat83_file_name(path), path.read_bytes()) for path in args.file]
    volume = VOLUMES[args.volume]
    image = build_image(boot_template, kernel, programs, volume, files)
    args.image.parent.mkdir(parents=True, exist_ok=True)
    args.image.write_bytes(image)
    print(
        f"Created {args.image} ({len(image)} bytes, FAT12 {volume.letter}: volume, "
        f"{volume.sectors_per_cluster} sector(s)/cluster); kernel: {len(kernel)} bytes, "
        f"{len(programs)} COM program(s), {len(files)} data file(s), data starts at LBA {volume.data_lba}"
    )


if __name__ == "__main__":
    main()
