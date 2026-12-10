#!/usr/bin/env python3
"""Create a bootable set of standard 1.44 MiB MYSCREEN installer floppies."""

from __future__ import annotations

import argparse
import math
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SECTOR_SIZE = 512
FLOPPY_SECTORS = 2880
FLOPPY_SIZE = FLOPPY_SECTORS * SECTOR_SIZE
A_DATA_LBA = 97
A_DATA_CLUSTERS = FLOPPY_SECTORS - A_DATA_LBA
SETUP_NAME = "SETUP.COM"
MANIFEST_NAME = "SETUP.MAN"
PAYLOAD_NAME = "CIMG.BIN"
# magic, version, disk number/count, reserved, total/start/count sectors, word-sum
MANIFEST = struct.Struct("<4sBBBBHHHI")


def validate_c_image(image: bytes) -> int:
    if len(image) % SECTOR_SIZE:
        raise SystemExit("C: image size must be a whole number of sectors")
    sectors = len(image) // SECTOR_SIZE
    bpb = image[:SECTOR_SIZE]
    expected = (
        (int.from_bytes(bpb[11:13], "little"), 512, "bytes per sector"),
        (bpb[13], 2, "sectors per cluster"),
        (int.from_bytes(bpb[14:16], "little"), 65, "reserved sectors"),
        (bpb[16], 2, "FAT count"),
        (int.from_bytes(bpb[17:19], "little"), 224, "root entries"),
        (int.from_bytes(bpb[19:21], "little"), sectors, "total sectors"),
        (bpb[21], 0xF8, "media descriptor"),
        (int.from_bytes(bpb[22:24], "little"), 12, "sectors per FAT"),
    )
    for actual, wanted, field in expected:
        if actual != wanted:
            raise SystemExit(f"invalid C: image {field}: expected {wanted}, got {actual}")
    if sectors != 8192:
        raise SystemExit(f"C: installer currently expects 8192 sectors, got {sectors}")
    if bpb[510:512] != b"\x55\xaa":
        raise SystemExit("C: image is missing the boot signature")
    if bpb[54:62] != b"FAT12   ":
        raise SystemExit("C: image does not have a FAT12 boot sector")
    return sectors


def word_sum(payload: bytes) -> int:
    """Match SETUP.COM's additive 32-bit sum of little-endian 16-bit words."""
    return sum(
        int.from_bytes(payload[offset : offset + 2], "little")
        for offset in range(0, len(payload), 2)
    ) & 0xFFFFFFFF


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("boot", type=Path, help="compiled 512-byte A: boot sector")
    parser.add_argument("kernel", type=Path, help="compiled MYSCREEN kernel")
    parser.add_argument("c_image", type=Path, help="complete 4 MiB C: raw image")
    parser.add_argument("setup_com", type=Path, help="compiled SETUP.COM installer")
    parser.add_argument("desktop_com", type=Path, help="compiled DESKTOP.COM program manager")
    parser.add_argument("prefix", type=Path, help="output prefix, e.g. build/myscreen-install")
    args = parser.parse_args()

    c_image = args.c_image.read_bytes()
    total_sectors = validate_c_image(c_image)
    if total_sectors > 0xFFFF:
        raise SystemExit("installer manifest supports at most 65535 target sectors")
    setup_com = args.setup_com.read_bytes()
    desktop_com = args.desktop_com.read_bytes()
    if not setup_com:
        raise SystemExit("SETUP.COM is empty")
    if len(setup_com) > 0xF000:
        raise SystemExit("SETUP.COM exceeds MYSCREEN's 60 KiB program limit")
    if args.setup_com.name.upper() != SETUP_NAME:
        raise SystemExit(f"installer program must be named {SETUP_NAME}")
    if not desktop_com:
        raise SystemExit("DESKTOP.COM is empty")
    if len(desktop_com) > 0xF000:
        raise SystemExit("DESKTOP.COM exceeds MYSCREEN's 60 KiB program limit")
    if args.desktop_com.name.upper() != "DESKTOP.COM":
        raise SystemExit("desktop program must be named DESKTOP.COM")

    setup_clusters = math.ceil(len(setup_com) / SECTOR_SIZE)
    desktop_clusters = math.ceil(len(desktop_com) / SECTOR_SIZE)
    manifest_clusters = math.ceil(MANIFEST.size / SECTOR_SIZE)
    chunk_sectors = A_DATA_CLUSTERS - setup_clusters - desktop_clusters - manifest_clusters
    if chunk_sectors < 65:
        raise SystemExit("SETUP.COM leaves too little room for an installation chunk")
    disk_count = math.ceil(total_sectors / chunk_sectors)
    if disk_count > 255:
        raise SystemExit("too many floppy disks for the installer manifest")

    args.prefix.parent.mkdir(parents=True, exist_ok=True)
    mkimage = ROOT / "tools" / "mkimage.py"
    outputs: list[Path] = []
    expected_start = 0
    with tempfile.TemporaryDirectory(prefix="myscreen-install-set-") as temporary:
        temp = Path(temporary)
        for disk_number in range(1, disk_count + 1):
            sector_count = min(chunk_sectors, total_sectors - expected_start)
            byte_start = expected_start * SECTOR_SIZE
            byte_end = (expected_start + sector_count) * SECTOR_SIZE
            payload = c_image[byte_start:byte_end]
            payload_path = temp / PAYLOAD_NAME
            manifest_path = temp / MANIFEST_NAME
            payload_path.write_bytes(payload)
            manifest_path.write_bytes(
                MANIFEST.pack(
                    b"MSIN",
                    1,
                    disk_number,
                    disk_count,
                    0,
                    total_sectors,
                    expected_start,
                    sector_count,
                    word_sum(payload),
                )
            )
            output = args.prefix.parent / f"{args.prefix.name}-{disk_number}.img"
            command = [
                sys.executable,
                str(mkimage),
                str(args.boot),
                str(args.kernel),
                str(output),
                "--volume",
                "A",
                "--program",
                str(args.setup_com),
            ]
            if disk_number == 1:
                command.extend(("--file", str(args.desktop_com)))
            command.extend(("--file", str(payload_path), "--file", str(manifest_path)))
            subprocess.run(command, check=True, cwd=ROOT)
            if output.stat().st_size != FLOPPY_SIZE:
                raise SystemExit(f"installer disk is not a standard 1.44 MiB image: {output}")
            outputs.append(output)
            last_sector = expected_start + sector_count - 1
            print(
                f"Disk {disk_number}/{disk_count}: C: sectors {expected_start}.."
                f"{last_sector} ({output}, {FLOPPY_SIZE} bytes)"
            )
            expected_start += sector_count

    if expected_start != total_sectors:
        raise SystemExit(f"installer set covers {expected_start} of {total_sectors} C: sectors")
    print(f"Created {len(outputs)} bootable installation floppy image(s).")


if __name__ == "__main__":
    main()
