#!/usr/bin/env python3
"""Exercise the MYSCREEN FAT12 shell in a small BIOS-backed x86 emulator."""

from __future__ import annotations

import sys
import tempfile
from pathlib import Path
import subprocess

from unicorn import UC_ARCH_X86, UC_HOOK_INTR, UC_MODE_16, Uc
from unicorn.x86_const import (
    UC_X86_REG_AX,
    UC_X86_REG_BX,
    UC_X86_REG_CH,
    UC_X86_REG_CL,
    UC_X86_REG_CS,
    UC_X86_REG_DH,
    UC_X86_REG_DL,
    UC_X86_REG_DS,
    UC_X86_REG_EFLAGS,
    UC_X86_REG_ES,
    UC_X86_REG_SP,
    UC_X86_REG_SS,
)

ROOT = Path(__file__).resolve().parents[1]
SECTOR_SIZE = 512
FAT1_LBA = 65
FAT2_LBA = 74
ROOT_LBA = 83
DATA_LBA = 97
IMAGE_SIZE = 1_474_560


def fat12_entry(fat: bytes, cluster: int) -> int:
    offset = cluster + cluster // 2
    packed = int.from_bytes(fat[offset : offset + 2], "little")
    return (packed >> 4) & 0x0FFF if cluster & 1 else packed & 0x0FFF


def root_entries(image: bytes) -> list[bytes]:
    root = image[ROOT_LBA * SECTOR_SIZE : DATA_LBA * SECTOR_SIZE]
    entries = []
    for offset in range(0, 224 * 32, 32):
        entry = root[offset : offset + 32]
        if entry[0] == 0:
            break
        if entry[0] != 0xE5 and not (entry[11] & 0x08):
            entries.append(entry)
    return entries


def directory_entries(image: bytes, fat: bytes, first_cluster: int) -> list[bytes]:
    entries: list[bytes] = []
    cluster = first_cluster
    visited: set[int] = set()
    while 2 <= cluster <= 2784 and cluster not in visited:
        visited.add(cluster)
        start = (DATA_LBA + cluster - 2) * SECTOR_SIZE
        block = image[start : start + SECTOR_SIZE]
        for offset in range(0, SECTOR_SIZE, 32):
            entry = block[offset : offset + 32]
            if entry[0] == 0:
                return entries
            if entry[0] != 0xE5 and entry[0] != ord(".") and not (entry[11] & 0x08):
                entries.append(entry)
        cluster = fat12_entry(fat, cluster)
        if cluster >= 0x0FF8:
            return entries
    raise AssertionError("invalid or cyclic FAT12 directory chain")


def find_entry(entries: list[bytes], short_name: bytes) -> bytes:
    for entry in entries:
        if entry[:11] == short_name:
            return entry
    raise AssertionError(f"FAT12 entry not found: {short_name!r}")


def read_file(image: bytes, fat: bytes, entry: bytes) -> bytes:
    size = int.from_bytes(entry[28:32], "little")
    cluster = int.from_bytes(entry[26:28], "little")
    output = bytearray()
    visited: set[int] = set()
    while size and 2 <= cluster <= 2784 and cluster not in visited:
        visited.add(cluster)
        start = (DATA_LBA + cluster - 2) * SECTOR_SIZE
        output.extend(image[start : start + SECTOR_SIZE])
        cluster = fat12_entry(fat, cluster)
        if cluster >= 0x0FF8:
            break
    if len(output) < size:
        raise AssertionError("file's FAT12 chain is shorter than its directory size")
    return bytes(output[:size])


def screen_text(uc: Uc) -> str:
    screen = uc.mem_read(0xB8000, 4000)
    lines = []
    for row in range(25):
        line = bytes(screen[row * 160 + column * 2] for column in range(80))
        lines.append(line.decode("ascii", "replace").rstrip())
    return "\n".join(lines)


def run_shell(image_path: Path, kernel: bytes, commands: list[str]) -> str:
    image = bytearray(image_path.read_bytes())
    if len(image) != IMAGE_SIZE:
        raise AssertionError(f"unexpected floppy image size: {len(image)}")

    uc = Uc(UC_ARCH_X86, UC_MODE_16)
    uc.mem_map(0, 0x110000)
    uc.mem_write(0x8000, kernel)
    uc.mem_write(0xB8000, b"\0" * 4000)
    uc.reg_write(UC_X86_REG_CS, 0)
    uc.reg_write(UC_X86_REG_DS, 0)
    uc.reg_write(UC_X86_REG_ES, 0)
    uc.reg_write(UC_X86_REG_SS, 0)
    uc.reg_write(UC_X86_REG_SP, 0x7000)
    uc.reg_write(UC_X86_REG_EFLAGS, 0x0202)
    uc.reg_write(UC_X86_REG_DL, 0)

    keys = [ord(character) for command in commands for character in command + "\r"]

    def interrupt(machine: Uc, number: int, _user_data: object) -> None:
        flags = machine.reg_read(UC_X86_REG_EFLAGS)
        if number == 0x13:
            ax = machine.reg_read(UC_X86_REG_AX)
            function = (ax >> 8) & 0xFF
            if function in (0x02, 0x03):
                cylinder = machine.reg_read(UC_X86_REG_CH) & 0xFF
                sector = machine.reg_read(UC_X86_REG_CL) & 0x3F
                head = machine.reg_read(UC_X86_REG_DH) & 0xFF
                drive = machine.reg_read(UC_X86_REG_DL) & 0xFF
                if drive != 0 or sector == 0:
                    raise AssertionError("kernel requested an unsupported BIOS drive/sector")
                lba = (cylinder * 2 + head) * 18 + sector - 1
                count = ax & 0xFF
                start = lba * SECTOR_SIZE
                length = count * SECTOR_SIZE
                if start + length > len(image):
                    raise AssertionError(f"BIOS disk transfer is out of range: LBA {lba}")
                address = (machine.reg_read(UC_X86_REG_ES) & 0xFFFF) * 16
                address += machine.reg_read(UC_X86_REG_BX) & 0xFFFF
                if function == 0x02:
                    machine.mem_write(address, bytes(image[start : start + length]))
                else:
                    image[start : start + length] = machine.mem_read(address, length)
            elif function != 0:
                raise AssertionError(f"unsupported INT 13h function {function:#x}")
            machine.reg_write(UC_X86_REG_EFLAGS, flags & ~1)
        elif number == 0x16:
            if keys:
                machine.reg_write(UC_X86_REG_AX, machine.reg_read(UC_X86_REG_AX) & 0xFF00 | keys.pop(0))
            else:
                machine.emu_stop()
        elif number == 0x10:
            if (machine.reg_read(UC_X86_REG_AX) >> 8) == 0x03:
                machine.reg_write(UC_X86_REG_DH, 0)
                machine.reg_write(UC_X86_REG_DL, 0)
            machine.reg_write(UC_X86_REG_EFLAGS, flags & ~1)
        elif number == 0x1A:
            machine.reg_write(UC_X86_REG_EFLAGS, flags & ~1)
        else:
            raise AssertionError(f"unexpected BIOS interrupt {number:#x}")

    uc.hook_add(UC_HOOK_INTR, interrupt)
    uc.emu_start(0x8000, 0x100000, count=100_000_000)
    if keys:
        raise AssertionError(f"shell did not consume all keyboard input ({len(keys)} keys remain)")
    image_path.write_bytes(image)
    return screen_text(uc)


def main() -> None:
    build = ROOT / "build"
    kernel = (build / "kernel.bin").read_bytes()
    big_payload = bytes((index * 37 + 11) & 0xFF for index in range(1500))

    with tempfile.TemporaryDirectory(prefix="myscreen-fs-test-") as temporary:
        temp = Path(temporary)
        big_program = temp / "BIG.COM"
        test_image = temp / "filesystem.img"
        big_program.write_bytes(big_payload)
        subprocess.run(
            [
                sys.executable,
                str(ROOT / "tools" / "mkimage.py"),
                str(build / "boot.bin"),
                str(build / "kernel.bin"),
                str(test_image),
                "--program",
                str(build / "HELLO.COM"),
                "--program",
                str(big_program),
            ],
            check=True,
            cwd=ROOT,
            capture_output=True,
            text=True,
        )

        commands = [
            "MD WORK",
            "MD WORK\\SUB",
            "WRITE WORK\\NOTE.TXT Keep Mixed Case",
            "COPY WORK\\NOTE.TXT WORK\\SUB",
            "REN WORK\\NOTE.TXT RENAMED.TXT",
            "WRITE WORK\\BIG.BIN stale-data",
            "COPY BIG.COM WORK\\BIG.BIN",
            "MD MANY",
            *[f"WRITE MANY\\F{index:02d}.TXT entry-{index}" for index in range(15)],
            "DEL MANY\\F00.TXT",
            "WRITE MANY\\NEW.TXT reused-slot",
            "DIR A:/WORK",
        ]
        screen = run_shell(test_image, kernel, commands)
        for expected in ("Directory of A:\\WORK", "SUB  <DIR>", "RENAMED.TXT", "BIG.BIN"):
            if expected not in screen:
                raise AssertionError(f"shell output is missing {expected!r}:\n{screen}")

        image = test_image.read_bytes()
        fat1 = image[FAT1_LBA * SECTOR_SIZE : (FAT1_LBA + 9) * SECTOR_SIZE]
        fat2 = image[FAT2_LBA * SECTOR_SIZE : (FAT2_LBA + 9) * SECTOR_SIZE]
        if fat1 != fat2:
            raise AssertionError("FAT copies are not synchronized")
        root = root_entries(image)
        work = find_entry(root, b"WORK       ")
        many = find_entry(root, b"MANY       ")
        if not (work[11] & 0x10) or not (many[11] & 0x10):
            raise AssertionError("MD did not create directory entries")

        work_cluster = int.from_bytes(work[26:28], "little")
        work_files = directory_entries(image, fat1, work_cluster)
        sub = find_entry(work_files, b"SUB        ")
        renamed = find_entry(work_files, b"RENAMED TXT")
        copied_big = find_entry(work_files, b"BIG     BIN")
        if not (sub[11] & 0x10):
            raise AssertionError("nested directory did not retain the directory attribute")
        if read_file(image, fat1, renamed) != b"Keep Mixed Case":
            raise AssertionError("WRITE/REN did not preserve the file payload")
        if read_file(image, fat1, copied_big) != big_payload:
            raise AssertionError("COPY did not duplicate the complete multi-cluster file")

        sub_cluster = int.from_bytes(sub[26:28], "little")
        sub_files = directory_entries(image, fat1, sub_cluster)
        if read_file(image, fat1, find_entry(sub_files, b"NOTE    TXT")) != b"Keep Mixed Case":
            raise AssertionError("COPY to an existing directory did not preserve the source name/data")

        many_cluster = int.from_bytes(many[26:28], "little")
        many_chain = []
        cluster = many_cluster
        while 2 <= cluster <= 2784 and cluster not in many_chain:
            many_chain.append(cluster)
            cluster = fat12_entry(fat1, cluster)
            if cluster >= 0x0FF8:
                break
        if len(many_chain) < 2:
            raise AssertionError("subdirectory did not grow after its first cluster filled")
        many_files = directory_entries(image, fat1, many_cluster)
        names = {entry[:11] for entry in many_files}
        if b"F00     TXT" in names or b"NEW     TXT" not in names:
            raise AssertionError("deleted directory slots were not reused correctly")
        if read_file(image, fat1, find_entry(many_files, b"NEW     TXT")) != b"reused-slot":
            raise AssertionError("reused directory slot contains the wrong file")

        current_screen = run_shell(
            test_image,
            kernel,
            [
                "CD A:\\WORK\\SUB",
                "CD A:",
                "TYPE NOTE.TXT",
                "CD ..",
                "CD SUB",
                "RD A:\\WORK",
            ],
        )
        for expected in ("Current directory: A:\\WORK\\SUB", "Keep Mixed Case", "Cannot remove the current directory"):
            if expected not in current_screen:
                raise AssertionError(f"CD/TYPE/RD output is missing {expected!r}:\n{current_screen}")

        cleanup_screen = run_shell(
            test_image,
            kernel,
            [
                "CD ..",
                "CD ..",
                "DIR A:/WORK",
                "RD A:\\WORK\\SUB",
                "DEL A:\\WORK\\SUB/NOTE.TXT",
                "RD A:\\WORK\\SUB",
                "DEL A:\\WORK\\RENAMED.TXT",
                "DEL A:\\WORK\\BIG.BIN",
                "RD A:\\WORK",
                "MKDIR TEMP",
                "RMDIR TEMP",
                "CD A:",
                "DIR",
            ],
        )
        if "Directory is not empty." not in cleanup_screen:
            raise AssertionError(f"RD did not reject a non-empty directory:\n{cleanup_screen}")
        final_image = test_image.read_bytes()
        final_root_names = {entry[:11] for entry in root_entries(final_image)}
        if b"WORK       " in final_root_names or b"TEMP       " in final_root_names:
            raise AssertionError("RD/RMDIR failed to remove empty directories")
        print("FAT12 directory/path shell tests passed (CD, MD, RD, COPY, REN, DIR, TYPE, DEL).")


if __name__ == "__main__":
    main()
