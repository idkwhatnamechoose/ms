#!/usr/bin/env python3
"""Validate the multi-floppy installer and exercise its BIOS install paths."""

from __future__ import annotations

import struct
import tempfile
from pathlib import Path

import test_fs_emulator as emulator

ROOT = Path(__file__).resolve().parents[1]
SECTOR_SIZE = 512
FLOPPY_SIZE = 1_474_560
C_IMAGE_SIZE = 4_194_304
C_TOTAL_SECTORS = 8192
MANIFEST = struct.Struct("<4sBBBBHHHI")


def word_sum(payload: bytes) -> int:
    return sum(
        int.from_bytes(payload[offset : offset + 2], "little")
        for offset in range(0, len(payload), 2)
    ) & 0xFFFFFFFF


def installer_disks(build: Path) -> list[Path]:
    disks = sorted(
        build.glob("myscreen-install-*.img"),
        key=lambda path: int(path.stem.rsplit("-", 1)[1]),
    )
    if len(disks) < 2:
        raise AssertionError("installer output must span at least two floppy disks")
    return disks


def validate_media_set(disks: list[Path], c_image: bytes, setup_com: bytes) -> None:
    expected_start = 0
    for disk_number, path in enumerate(disks, start=1):
        image = path.read_bytes()
        if len(image) != FLOPPY_SIZE:
            raise AssertionError(f"{path.name} is not a standard 1.44 MiB floppy image")
        if image[510:512] != b"\x55\xaa":
            raise AssertionError(f"{path.name} is not bootable")
        if image[:3] != (ROOT / "build" / "boot.bin").read_bytes()[:3]:
            raise AssertionError(f"{path.name} does not use the MYSCREEN boot sector")

        fat = emulator.volume_fat(image, "A")
        entries = emulator.root_entries(image, "A")
        setup_entry = emulator.find_entry(entries, b"SETUP   COM")
        payload_entry = emulator.find_entry(entries, b"CIMG    BIN")
        manifest_entry = emulator.find_entry(entries, b"SETUP   MAN")
        if emulator.read_file(image, fat, setup_entry, "A") != setup_com:
            raise AssertionError(f"{path.name} contains a different SETUP.COM")

        manifest_bytes = emulator.read_file(image, fat, manifest_entry, "A")
        if len(manifest_bytes) != MANIFEST.size:
            raise AssertionError(f"{path.name} has an invalid manifest size")
        (
            magic,
            version,
            recorded_disk,
            recorded_count,
            reserved,
            total_sectors,
            start_sector,
            sector_count,
            checksum,
        ) = MANIFEST.unpack(manifest_bytes)
        payload = emulator.read_file(image, fat, payload_entry, "A")
        if magic != b"MSIN" or version != 1 or reserved != 0:
            raise AssertionError(f"{path.name} has an unsupported installer manifest")
        if recorded_disk != disk_number or recorded_count != len(disks):
            raise AssertionError(f"{path.name} has an out-of-order disk number")
        if total_sectors != C_TOTAL_SECTORS or start_sector != expected_start:
            raise AssertionError(f"{path.name} has a missing or overlapping sector range")
        if sector_count == 0 or len(payload) != sector_count * SECTOR_SIZE:
            raise AssertionError(f"{path.name} has an incomplete C: payload")
        if checksum != word_sum(payload):
            raise AssertionError(f"{path.name} payload checksum is invalid")
        if payload != c_image[start_sector * SECTOR_SIZE : (start_sector + sector_count) * SECTOR_SIZE]:
            raise AssertionError(f"{path.name} payload does not match the C: image")
        expected_start += sector_count

    if expected_start != C_TOTAL_SECTORS:
        raise AssertionError(f"installer set covers {expected_start} of {C_TOTAL_SECTORS} sectors")


def corrupt_payload(path: Path, output: Path) -> None:
    damaged = bytearray(path.read_bytes())
    fat = emulator.volume_fat(damaged, "A")
    payload_entry = emulator.find_entry(emulator.root_entries(damaged, "A"), b"CIMG    BIN")
    cluster = int.from_bytes(payload_entry[26:28], "little")
    lba = emulator.cluster_lba("A", cluster)
    damaged[lba * SECTOR_SIZE + 17] ^= 0x5A
    output.write_bytes(damaged)


def test_installer(build: Path, kernel: bytes, temp: Path) -> None:
    disks = installer_disks(build)
    c_image = (build / "myscreen-c.img").read_bytes()
    setup_com = (build / "SETUP.COM").read_bytes()
    if len(c_image) != C_IMAGE_SIZE:
        raise AssertionError("the installer target image is not 4 MiB")
    validate_media_set(disks, c_image, setup_com)

    # Simulate the user inserting one damaged disk 2, then retrying with the
    # correct disk. The installer must checksum each payload before writing it.
    damaged_disk2 = temp / "myscreen-install-2-damaged.img"
    corrupt_payload(disks[1], damaged_disk2)
    media_sequence = [disks[0], damaged_disk2, disks[1], *disks[2:]]
    raw_target = temp / "blank-c.img"
    raw_target.write_bytes(b"\0" * C_IMAGE_SIZE)
    format_screen, format_stats = emulator.run_shell(
        disks[0],
        kernel,
        ["2", "ERASE", "", "", ""],
        hard_disk_path=raw_target,
        boot=True,
        floppy_media_paths=media_sequence,
    )
    if "checksum mismatch" not in format_screen:
        raise AssertionError(f"installer did not reject the damaged disk:\n{format_screen}")
    if "Format/install complete" not in format_screen:
        raise AssertionError(f"multi-disk format/install did not finish:\n{format_screen}")
    if format_stats["media_swaps"] != len(media_sequence) - 1:
        raise AssertionError(f"installer did not request and change each floppy: {format_stats}")
    if format_stats["edd_writes"] != C_TOTAL_SECTORS:
        raise AssertionError(f"format mode did not write every C: sector: {format_stats}")
    if raw_target.read_bytes() != c_image:
        raise AssertionError("format/install did not reproduce the complete C: image")

    # Prepare a populated C: volume. Preserve mode updates only the boot sector
    # and 64 reserved kernel sectors while retaining the BPB and all files.
    preserve_target = temp / "preserve-c.img"
    preserve_target.write_bytes(c_image)
    standard_floppy = build / "myscreen.img"
    marker_screen, _ = emulator.run_shell(
        standard_floppy,
        kernel,
        ["WRITE C:\\KEEP.TXT installer-preservation-check"],
        hard_disk_path=preserve_target,
    )
    if "Saved: KEEP.TXT" not in marker_screen:
        raise AssertionError("could not create the C: preservation marker")
    before_preserve = preserve_target.read_bytes()
    preserve_screen, preserve_stats = emulator.run_shell(
        disks[0],
        kernel,
        ["1"],
        hard_disk_path=preserve_target,
        boot=True,
    )
    if "all BPB and file data preserved" not in preserve_screen:
        raise AssertionError(f"preserve mode did not report success:\n{preserve_screen}")
    if preserve_stats["edd_writes"] != 65:
        raise AssertionError(f"preserve mode wrote outside the reserved OS area: {preserve_stats}")
    after_preserve = preserve_target.read_bytes()
    if after_preserve[3:62] != before_preserve[3:62]:
        raise AssertionError("preserve mode changed the target BPB")
    if after_preserve[65 * SECTOR_SIZE :] != before_preserve[65 * SECTOR_SIZE :]:
        raise AssertionError("preserve mode changed FAT, root directory, or file data")
    if after_preserve[:3] != c_image[:3] or after_preserve[62:SECTOR_SIZE] != c_image[62:SECTOR_SIZE]:
        raise AssertionError("preserve mode did not install the MYSCREEN boot code")
    if after_preserve[SECTOR_SIZE : 65 * SECTOR_SIZE] != c_image[SECTOR_SIZE : 65 * SECTOR_SIZE]:
        raise AssertionError("preserve mode did not install all reserved kernel sectors")
    preserved_fat = emulator.volume_fat(after_preserve, "C")
    preserved_entries = emulator.root_entries(after_preserve, "C")
    marker = emulator.find_entry(preserved_entries, b"KEEP    TXT")
    if emulator.read_file(after_preserve, preserved_fat, marker, "C") != b"installer-preservation-check":
        raise AssertionError("preserve mode lost the user's C: file")

    # SETUP remains callable from the DOS-style shell, not just through boot.
    command_screen, _ = emulator.run_shell(
        disks[0],
        kernel,
        ["A:", "SETUP", "Q"],
        hard_disk_path=preserve_target,
        boot_drive=0x80,
    )
    if "MYSCREEN Setup" not in command_screen or "Setup cancelled" not in command_screen:
        raise AssertionError(f"SETUP shell command did not launch the installer:\n{command_screen}")

    # Typing anything except the exact destructive confirmation must do no I/O.
    cancel_target = temp / "cancel-c.img"
    cancel_target.write_bytes(before_preserve)
    before_cancel = cancel_target.read_bytes()
    cancel_screen, cancel_stats = emulator.run_shell(
        disks[0],
        kernel,
        ["2", "ERASE NOW"],
        hard_disk_path=cancel_target,
        boot=True,
    )
    if "Setup cancelled" not in cancel_screen:
        raise AssertionError(f"format confirmation did not cancel safely:\n{cancel_screen}")
    if cancel_stats["edd_writes"] != 0 or cancel_target.read_bytes() != before_cancel:
        raise AssertionError("format confirmation cancellation modified C:")


def main() -> None:
    build = ROOT / "build"
    kernel = (build / "kernel.bin").read_bytes()
    with tempfile.TemporaryDirectory(prefix="myscreen-installer-test-") as temporary:
        test_installer(build, kernel, Path(temporary))
    print("Multi-floppy SETUP, checksums, disk changes, preserve, format, and confirmation tests passed.")


if __name__ == "__main__":
    main()
