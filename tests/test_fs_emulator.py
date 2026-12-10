#!/usr/bin/env python3
"""Exercise MYSCREEN FAT12 volumes and boot/install paths in Unicorn."""

from __future__ import annotations

import subprocess
import sys
import tempfile
from pathlib import Path

from unicorn import UC_ARCH_X86, UC_HOOK_INTR, UC_MODE_16, Uc
from unicorn.x86_const import (
    UC_X86_REG_AX,
    UC_X86_REG_BX,
    UC_X86_REG_CH,
    UC_X86_REG_CL,
    UC_X86_REG_CS,
    UC_X86_REG_CX,
    UC_X86_REG_DH,
    UC_X86_REG_DL,
    UC_X86_REG_DS,
    UC_X86_REG_EFLAGS,
    UC_X86_REG_ES,
    UC_X86_REG_IP,
    UC_X86_REG_SI,
    UC_X86_REG_SP,
    UC_X86_REG_SS,
)

ROOT = Path(__file__).resolve().parents[1]
SECTOR_SIZE = 512
BOOT_RESERVED_SECTORS = 65
BOOT_KERNEL_SECTORS = 64
ROOT_ENTRIES = 224
VOLUMES = {
    "A": {
        "bios_drive": 0x00,
        "total_sectors": 2880,
        "sectors_per_cluster": 1,
        "fat1_lba": 65,
        "fat2_lba": 74,
        "fat_sectors": 9,
        "root_lba": 83,
        "root_sectors": 14,
        "data_lba": 97,
        "cluster_count": 2783,
        "max_cluster": 2784,
        "media": 0xF0,
        "image_size": 1_474_560,
    },
    "C": {
        "bios_drive": 0x80,
        "total_sectors": 8192,
        "sectors_per_cluster": 2,
        "fat1_lba": 65,
        "fat2_lba": 77,
        "fat_sectors": 12,
        "root_lba": 89,
        "root_sectors": 14,
        "data_lba": 103,
        "cluster_count": 4044,
        "max_cluster": 4045,
        "media": 0xF8,
        "image_size": 4_194_304,
    },
}


def fat12_entry(fat: bytes | bytearray, cluster: int) -> int:
    offset = cluster + cluster // 2
    packed = int.from_bytes(fat[offset : offset + 2], "little")
    return (packed >> 4) & 0x0FFF if cluster & 1 else packed & 0x0FFF


def volume_fat(image: bytes | bytearray, volume: str, copy: int = 1) -> bytes:
    layout = VOLUMES[volume]
    start = layout[f"fat{copy}_lba"] * SECTOR_SIZE
    length = layout["fat_sectors"] * SECTOR_SIZE
    return bytes(image[start : start + length])


def root_entries(image: bytes | bytearray, volume: str) -> list[bytes]:
    layout = VOLUMES[volume]
    start = layout["root_lba"] * SECTOR_SIZE
    end = start + layout["root_sectors"] * SECTOR_SIZE
    root = image[start:end]
    entries = []
    for offset in range(0, ROOT_ENTRIES * 32, 32):
        entry = bytes(root[offset : offset + 32])
        if entry[0] == 0:
            break
        if entry[0] != 0xE5 and not (entry[11] & 0x08):
            entries.append(entry)
    return entries


def cluster_lba(volume: str, cluster: int) -> int:
    layout = VOLUMES[volume]
    return layout["data_lba"] + (cluster - 2) * layout["sectors_per_cluster"]


def directory_entries(
    image: bytes | bytearray, fat: bytes, first_cluster: int, volume: str
) -> list[bytes]:
    layout = VOLUMES[volume]
    entries: list[bytes] = []
    cluster = first_cluster
    visited: set[int] = set()
    while 2 <= cluster <= layout["max_cluster"] and cluster not in visited:
        visited.add(cluster)
        start = cluster_lba(volume, cluster) * SECTOR_SIZE
        length = layout["sectors_per_cluster"] * SECTOR_SIZE
        block = image[start : start + length]
        for offset in range(0, length, 32):
            entry = bytes(block[offset : offset + 32])
            if entry[0] == 0:
                return entries
            if entry[0] in (0xE5, ord(".")) or (entry[11] & 0x08):
                continue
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


def read_file(image: bytes | bytearray, fat: bytes, entry: bytes, volume: str) -> bytes:
    layout = VOLUMES[volume]
    size = int.from_bytes(entry[28:32], "little")
    cluster = int.from_bytes(entry[26:28], "little")
    cluster_bytes = layout["sectors_per_cluster"] * SECTOR_SIZE
    output = bytearray()
    visited: set[int] = set()
    while size and 2 <= cluster <= layout["max_cluster"] and cluster not in visited:
        visited.add(cluster)
        start = cluster_lba(volume, cluster) * SECTOR_SIZE
        output.extend(image[start : start + cluster_bytes])
        cluster = fat12_entry(fat, cluster)
        if cluster >= 0x0FF8:
            break
    if len(output) < size:
        raise AssertionError("file's FAT12 chain is shorter than its directory size")
    return bytes(output[:size])


def build_image(
    output: Path,
    volume: str,
    programs: list[Path],
    files: list[Path] | None = None,
) -> None:
    command = [
        sys.executable,
        str(ROOT / "tools" / "mkimage.py"),
        str(ROOT / "build" / "boot.bin"),
        str(ROOT / "build" / "kernel.bin"),
        str(output),
        "--volume",
        volume,
    ]
    for program in programs:
        command.extend(("--program", str(program)))
    for file in files or []:
        command.extend(("--file", str(file)))
    subprocess.run(command, check=True, cwd=ROOT, capture_output=True, text=True)


def screen_text(uc: Uc) -> str:
    screen = uc.mem_read(0xB8000, 4000)
    lines = []
    for row in range(25):
        line = bytes(screen[row * 160 + column * 2] for column in range(80))
        lines.append(line.decode("ascii", "replace").rstrip())
    return "\n".join(lines)


def run_shell(
    floppy_path: Path,
    kernel: bytes,
    commands: list[str],
    *,
    hard_disk_path: Path | None = None,
    boot_drive: int = 0x00,
    boot: bool = False,
    floppy_media_paths: list[Path] | None = None,
    initial_key_words: list[int] | None = None,
    extra_key_words: list[int] | None = None,
) -> tuple[str, dict[str, int]]:
    paths = {0x00: floppy_path}
    if hard_disk_path is not None:
        paths[0x80] = hard_disk_path
    if floppy_media_paths is not None:
        if not floppy_media_paths or floppy_media_paths[0] != floppy_path:
            raise AssertionError("floppy_media_paths must begin with the attached boot floppy")
        floppy_media = [bytearray(path.read_bytes()) for path in floppy_media_paths]
        disks = {0x00: floppy_media[0]}
        for drive, path in paths.items():
            if drive != 0:
                disks[drive] = bytearray(path.read_bytes())
    else:
        floppy_media = None
        disks = {drive: bytearray(path.read_bytes()) for drive, path in paths.items()}
    for drive, image in disks.items():
        expected = VOLUMES["A" if drive == 0 else "C"]["image_size"]
        if len(image) != expected:
            raise AssertionError(f"unexpected disk size for BIOS drive {drive:#x}: {len(image)}")
    if boot_drive not in disks:
        raise AssertionError(f"requested boot drive {boot_drive:#x} is not attached")

    uc = Uc(UC_ARCH_X86, UC_MODE_16)
    uc.mem_map(0, 0x110000)
    uc.mem_write(0xB8000, b"\0" * 4000)
    if boot:
        uc.mem_write(0x7C00, bytes(disks[boot_drive][:SECTOR_SIZE]))
        start_address = 0x7C00
    else:
        uc.mem_write(0x8000, kernel)
        start_address = 0x8000
    uc.reg_write(UC_X86_REG_CS, 0)
    uc.reg_write(UC_X86_REG_DS, 0)
    uc.reg_write(UC_X86_REG_ES, 0)
    uc.reg_write(UC_X86_REG_SS, 0)
    uc.reg_write(UC_X86_REG_SP, 0x7000)
    uc.reg_write(UC_X86_REG_EFLAGS, 0x0202)
    uc.reg_write(UC_X86_REG_DL, boot_drive)

    keys = list(initial_key_words or [])
    keys.extend(ord(character) for command in commands for character in command + "\r")
    keys.extend(extra_key_words or [])
    stats = {
        "chs_reads": 0,
        "chs_writes": 0,
        "edd_reads": 0,
        "edd_writes": 0,
        "media_swaps": 0,
        "graphics_mode_entries": 0,
        "graphics_nonzero_pixels": 0,
        "graphics_distinct_colors": 0,
        "hello_demo_visible": 0,
    }
    key_enter_count = 0
    media_index = 0
    bios_cursor_row = 0
    bios_cursor_column = 0

    def set_carry(machine: Uc, enabled: bool) -> None:
        flags = machine.reg_read(UC_X86_REG_EFLAGS)
        machine.reg_write(UC_X86_REG_EFLAGS, flags | 1 if enabled else flags & ~1)

    def set_zero(machine: Uc, enabled: bool) -> None:
        flags = machine.reg_read(UC_X86_REG_EFLAGS)
        machine.reg_write(UC_X86_REG_EFLAGS, flags | 0x40 if enabled else flags & ~0x40)

    def transfer(
        machine: Uc,
        drive: int,
        lba: int,
        count: int,
        address: int,
        write: bool,
        extended: bool,
    ) -> bool:
        disk = disks.get(drive)
        start = lba * SECTOR_SIZE
        length = count * SECTOR_SIZE
        if disk is None or count <= 0 or start < 0 or start + length > len(disk):
            return False
        if extended:
            stats["edd_writes" if write else "edd_reads"] += 1
        else:
            stats["chs_writes" if write else "chs_reads"] += 1
        if write:
            disk[start : start + length] = machine.mem_read(address, length)
        else:
            machine.mem_write(address, bytes(disk[start : start + length]))
        return True

    def invoke_guest_interrupt(machine: Uc, number: int) -> None:
        vector = bytes(machine.mem_read(number * 4, 4))
        offset = int.from_bytes(vector[0:2], "little")
        segment = int.from_bytes(vector[2:4], "little")
        if offset == 0 and segment == 0:
            raise AssertionError(f"guest interrupt {number:#x} has no installed vector")
        return_ip = machine.reg_read(UC_X86_REG_IP) & 0xFFFF
        return_cs = machine.reg_read(UC_X86_REG_CS) & 0xFFFF
        return_flags = machine.reg_read(UC_X86_REG_EFLAGS) & 0xFFFF
        stack_segment = machine.reg_read(UC_X86_REG_SS) & 0xFFFF
        stack_pointer = machine.reg_read(UC_X86_REG_SP) & 0xFFFF
        for value in (return_flags, return_cs, return_ip):
            stack_pointer = (stack_pointer - 2) & 0xFFFF
            machine.mem_write(
                (stack_segment << 4) + stack_pointer,
                value.to_bytes(2, "little"),
            )
        machine.reg_write(UC_X86_REG_SP, stack_pointer)
        machine.reg_write(UC_X86_REG_EFLAGS, return_flags & ~0x0300)
        machine.reg_write(UC_X86_REG_CS, segment)
        machine.reg_write(UC_X86_REG_IP, offset)

    def interrupt(machine: Uc, number: int, _user_data: object) -> None:
        nonlocal key_enter_count, media_index, bios_cursor_row, bios_cursor_column
        flags = machine.reg_read(UC_X86_REG_EFLAGS)
        if number == 0x13:
            ax = machine.reg_read(UC_X86_REG_AX)
            function = (ax >> 8) & 0xFF
            drive = machine.reg_read(UC_X86_REG_DL) & 0xFF
            if function == 0:
                set_carry(machine, drive not in disks)
                return
            if function == 0x41:
                bx = machine.reg_read(UC_X86_REG_BX) & 0xFFFF
                if drive == 0x80 and bx == 0x55AA:
                    machine.reg_write(UC_X86_REG_BX, 0xAA55)
                    machine.reg_write(UC_X86_REG_CX, 1)
                    machine.reg_write(UC_X86_REG_AX, (ax & 0x00FF) | 0x3000)
                    set_carry(machine, False)
                else:
                    set_carry(machine, True)
                return
            if function in (0x02, 0x03):
                cylinder = machine.reg_read(UC_X86_REG_CH) & 0xFF
                sector_reg = machine.reg_read(UC_X86_REG_CL) & 0xFF
                cylinder |= (sector_reg & 0xC0) << 2
                sector = sector_reg & 0x3F
                head = machine.reg_read(UC_X86_REG_DH) & 0xFF
                if drive != 0 or sector == 0:
                    set_carry(machine, True)
                    return
                lba = (cylinder * 2 + head) * 18 + sector - 1
                count = ax & 0xFF
                address = ((machine.reg_read(UC_X86_REG_ES) & 0xFFFF) << 4)
                address += machine.reg_read(UC_X86_REG_BX) & 0xFFFF
                success = transfer(machine, drive, lba, count, address, function == 0x03, False)
                set_carry(machine, not success)
                return
            if function in (0x42, 0x43):
                if drive != 0x80:
                    set_carry(machine, True)
                    return
                packet_address = ((machine.reg_read(UC_X86_REG_DS) & 0xFFFF) << 4)
                packet_address += machine.reg_read(UC_X86_REG_SI) & 0xFFFF
                packet = bytes(machine.mem_read(packet_address, 16))
                count = int.from_bytes(packet[2:4], "little")
                offset = int.from_bytes(packet[4:6], "little")
                segment = int.from_bytes(packet[6:8], "little")
                lba = int.from_bytes(packet[8:16], "little")
                address = (segment << 4) + offset
                success = transfer(machine, drive, lba, count, address, function == 0x43, True)
                set_carry(machine, not success)
                return
            set_carry(machine, True)
            return
        if number in (0x20, 0x21):
            invoke_guest_interrupt(machine, number)
        elif number == 0x16:
            function = (machine.reg_read(UC_X86_REG_AX) >> 8) & 0xFF
            if function == 0x01:
                if keys:
                    machine.reg_write(UC_X86_REG_AX, keys[0])
                    set_zero(machine, False)
                else:
                    set_zero(machine, True)
            elif function == 0x00:
                if keys:
                    console_text = bytes(machine.mem_read(0xB8000, 4000))[::2]
                    if b"Hello from MYSCREEN COM!" in console_text:
                        stats["hello_demo_visible"] = 1
                    key_word = keys.pop(0)
                    if (key_word & 0xFF) == 0x0D:
                        key_enter_count += 1
                        if floppy_media is not None and key_enter_count > 2:
                            if media_index + 1 < len(floppy_media):
                                media_index += 1
                                disks[0x00] = floppy_media[media_index]
                                stats["media_swaps"] += 1
                    machine.reg_write(UC_X86_REG_AX, key_word)
                else:
                    machine.emu_stop()
            else:
                raise AssertionError(f"unsupported BIOS keyboard function {function:#x}")
        elif number == 0x10:
            function = (machine.reg_read(UC_X86_REG_AX) >> 8) & 0xFF
            if function == 0x00:
                mode = machine.reg_read(UC_X86_REG_AX) & 0xFF
                if mode == 0x03:
                    machine.mem_write(0xB8000, bytes((0x20, 0x07)) * 2000)
                    bios_cursor_row = 0
                    bios_cursor_column = 0
                elif mode == 0x13:
                    machine.mem_write(0xA0000, bytes(320 * 200))
                    stats["graphics_mode_entries"] += 1
            elif function == 0x02:
                bios_cursor_row = machine.reg_read(UC_X86_REG_DH) & 0xFF
                bios_cursor_column = machine.reg_read(UC_X86_REG_DL) & 0xFF
            elif function == 0x03:
                machine.reg_write(UC_X86_REG_DH, bios_cursor_row)
                machine.reg_write(UC_X86_REG_DL, bios_cursor_column)
            elif function == 0x0E:
                character = machine.reg_read(UC_X86_REG_AX) & 0xFF
                if character == 0x0D:
                    bios_cursor_column = 0
                elif character == 0x0A:
                    bios_cursor_row = min(bios_cursor_row + 1, 24)
                elif character == 0x08:
                    bios_cursor_column = max(bios_cursor_column - 1, 0)
                elif character >= 0x20:
                    cell = bios_cursor_row * 80 + bios_cursor_column
                    machine.mem_write(0xB8000 + cell * 2, bytes((character, 0x07)))
                    bios_cursor_column += 1
                    if bios_cursor_column >= 80:
                        bios_cursor_column = 0
                        bios_cursor_row = min(bios_cursor_row + 1, 24)
            machine.reg_write(UC_X86_REG_EFLAGS, flags & ~1)
        elif number == 0x1A:
            machine.reg_write(UC_X86_REG_EFLAGS, flags & ~1)
        else:
            raise AssertionError(f"unexpected BIOS interrupt {number:#x}")

    uc.hook_add(UC_HOOK_INTR, interrupt)
    uc.emu_start(start_address, 0x100000, count=500_000_000)
    graphics = bytes(uc.mem_read(0xA0000, 320 * 200))
    stats["graphics_nonzero_pixels"] = sum(pixel != 0 for pixel in graphics)
    stats["graphics_distinct_colors"] = len(set(graphics))
    if keys:
        raise AssertionError(f"shell did not consume all keyboard input ({len(keys)} keys remain)")
    if floppy_media is None:
        floppy_path.write_bytes(disks[0x00])
    else:
        for path, image in zip(floppy_media_paths or [], floppy_media, strict=True):
            path.write_bytes(image)
    if hard_disk_path is not None:
        hard_disk_path.write_bytes(disks[0x80])
    return screen_text(uc), stats


def assert_fats_synced(image: bytes | bytearray, volume: str) -> bytes:
    fat1 = volume_fat(image, volume, 1)
    fat2 = volume_fat(image, volume, 2)
    if fat1 != fat2:
        raise AssertionError(f"FAT copies are not synchronized on {volume}:")
    return fat1


def test_desktop_autostart_and_nested_app(
    kernel: bytes, hello: Path, vc: Path, desktop: Path, temp: Path
) -> None:
    image_path = temp / "desktop-autostart-a.img"
    build_image(image_path, "A", [hello, vc, desktop])

    # Boot into the Program Manager, open VC.COM, launch the HELLO.COM demo,
    # then exit to the preserved text shell and run VER.
    screen, stats = run_shell(
        image_path,
        kernel,
        ["VER"],
        boot=True,
        initial_key_words=[0x1C0D, 0x4400, 0x4D00, 0x1C0D, 0x1E61, 0x4D00, 0x1C0D],
    )
    if "MYSCREEN OS version 0.8.0" not in screen:
        raise AssertionError(f"desktop did not return to the versioned shell:\\n{screen}")
    if (
        stats["graphics_mode_entries"] < 3
        or stats["graphics_nonzero_pixels"] < 60_000
        or stats["graphics_distinct_colors"] < 6
    ):
        raise AssertionError(f"Program Manager did not draw and restore its VGA desktop: {stats}")
    if stats["chs_reads"] == 0:
        raise AssertionError("desktop boot did not load its image through BIOS floppy reads")
    if stats["hello_demo_visible"] != 1:
        raise AssertionError("HELLO.COM did not render inside the desktop's text demo")


def test_desktop_autostart_from_c(
    kernel: bytes, hello: Path, vc: Path, desktop: Path, temp: Path
) -> None:
    floppy_path = temp / "desktop-boot-a.img"
    hard_disk_path = temp / "desktop-boot-c.img"
    build_image(floppy_path, "A", [hello])
    build_image(hard_disk_path, "C", [hello, vc, desktop])

    screen, stats = run_shell(
        floppy_path,
        kernel,
        ["VER"],
        hard_disk_path=hard_disk_path,
        boot_drive=0x80,
        boot=True,
        initial_key_words=[0x011B],
    )
    if "MYSCREEN OS version 0.8.0" not in screen:
        raise AssertionError(f"C: desktop did not return to its text shell:\\n{screen}")
    if (
        stats["graphics_mode_entries"] < 1
        or stats["graphics_nonzero_pixels"] < 60_000
        or stats["graphics_distinct_colors"] < 6
    ):
        raise AssertionError(f"C: Program Manager did not draw its VGA desktop: {stats}")
    if stats["edd_reads"] < BOOT_KERNEL_SECTORS:
        raise AssertionError(f"C: desktop boot did not load the kernel through EDD: {stats}")


def test_floppy_filesystem(kernel: bytes, hello: Path, big_program: Path, temp: Path) -> None:
    image_path = temp / "filesystem-a.img"
    build_image(image_path, "A", [hello, big_program])
    big_payload = big_program.read_bytes()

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
    screen, _ = run_shell(image_path, kernel, commands)
    for expected in ("Directory of A:\\WORK", "SUB  <DIR>", "RENAMED.TXT", "BIG.BIN"):
        if expected not in screen:
            raise AssertionError(f"A: shell output is missing {expected!r}:\n{screen}")

    image = image_path.read_bytes()
    fat = assert_fats_synced(image, "A")
    root = root_entries(image, "A")
    work = find_entry(root, b"WORK       ")
    many = find_entry(root, b"MANY       ")
    if not (work[11] & 0x10) or not (many[11] & 0x10):
        raise AssertionError("MD did not create A: directory entries")

    work_cluster = int.from_bytes(work[26:28], "little")
    work_files = directory_entries(image, fat, work_cluster, "A")
    sub = find_entry(work_files, b"SUB        ")
    renamed = find_entry(work_files, b"RENAMED TXT")
    copied_big = find_entry(work_files, b"BIG     BIN")
    if not (sub[11] & 0x10):
        raise AssertionError("nested A: directory did not retain its directory attribute")
    if read_file(image, fat, renamed, "A") != b"Keep Mixed Case":
        raise AssertionError("A: WRITE/REN did not preserve the file payload")
    if read_file(image, fat, copied_big, "A") != big_payload:
        raise AssertionError("A: COPY did not duplicate the complete file")

    sub_cluster = int.from_bytes(sub[26:28], "little")
    sub_files = directory_entries(image, fat, sub_cluster, "A")
    if read_file(image, fat, find_entry(sub_files, b"NOTE    TXT"), "A") != b"Keep Mixed Case":
        raise AssertionError("A: COPY to a directory did not preserve the source file")

    many_cluster = int.from_bytes(many[26:28], "little")
    many_chain = []
    cluster = many_cluster
    while 2 <= cluster <= VOLUMES["A"]["max_cluster"] and cluster not in many_chain:
        many_chain.append(cluster)
        cluster = fat12_entry(fat, cluster)
        if cluster >= 0x0FF8:
            break
    if len(many_chain) < 2:
        raise AssertionError("A: subdirectory did not grow after its first cluster filled")
    many_files = directory_entries(image, fat, many_cluster, "A")
    names = {entry[:11] for entry in many_files}
    if b"F00     TXT" in names or b"NEW     TXT" not in names:
        raise AssertionError("A: deleted directory slots were not reused correctly")
    if read_file(image, fat, find_entry(many_files, b"NEW     TXT"), "A") != b"reused-slot":
        raise AssertionError("A: reused directory slot contains the wrong file")

    current_screen, _ = run_shell(
        image_path,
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
    for expected in (
        "Current directory: A:\\WORK\\SUB",
        "Keep Mixed Case",
        "Cannot remove the current directory",
    ):
        if expected not in current_screen:
            raise AssertionError(f"A: CD/TYPE/RD output is missing {expected!r}:\n{current_screen}")

    cleanup_screen, _ = run_shell(
        image_path,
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
        raise AssertionError(f"A: RD did not reject a non-empty directory:\n{cleanup_screen}")
    final_root_names = {entry[:11] for entry in root_entries(image_path.read_bytes(), "A")}
    if b"WORK       " in final_root_names or b"TEMP       " in final_root_names:
        raise AssertionError("A: RD/RMDIR failed to remove empty directories")

    boot_screen, boot_stats = run_shell(image_path, kernel, ["DIR"], boot=True)
    if "Directory of A:\\" not in boot_screen or boot_stats["chs_reads"] == 0:
        raise AssertionError(f"A: BIOS CHS boot test failed:\n{boot_screen}")


def test_hard_disk_filesystem(
    kernel: bytes, hello: Path, big_program: Path, floppy_path: Path, temp: Path
) -> None:
    hard_disk_path = temp / "filesystem-c.img"
    build_image(hard_disk_path, "C", [hello, big_program])
    big_payload = big_program.read_bytes()

    screen, stats = run_shell(
        floppy_path,
        kernel,
        [
            "WRITE C:\\ROOT.TXT Root data survives on C",
            "MD C:\\WORK",
            "MD C:\\WORK\\SUB",
            "WRITE C:\\WORK\\NOTE.TXT C drive mixed data",
            "COPY C:\\BIG.COM C:\\WORK",
            "REN C:\\WORK\\NOTE.TXT C:\\WORK\\RENAMED.TXT",
            "cd C:\\WORK",
            "TYPE RENAMED.TXT",
            "DIR C:/WORK",
        ],
        hard_disk_path=hard_disk_path,
    )
    for expected in (
        "Current directory: C:\\",
        "Current directory: C:\\WORK",
        "C drive mixed data",
        "Directory of C:\\WORK",
        "RENAMED.TXT",
        "BIG.COM",
    ):
        if expected not in screen:
            raise AssertionError(f"C: shell output is missing {expected!r}:\n{screen}")
    if stats["edd_reads"] == 0 or stats["edd_writes"] == 0:
        raise AssertionError(f"C: filesystem operations did not use EDD/LBA: {stats}")
    if stats["chs_reads"] and stats["chs_writes"]:
        # A: is read during startup/command reset, but this test performs no A: writes.
        raise AssertionError(f"C: operations unexpectedly wrote through CHS: {stats}")

    image = hard_disk_path.read_bytes()
    layout = VOLUMES["C"]
    if len(image) != layout["image_size"]:
        raise AssertionError("C: raw image is not 4 MiB")
    if image[13] != 2 or int.from_bytes(image[14:16], "little") != 65:
        raise AssertionError("C: BPB does not use the required cluster/reserved layout")
    if volume_fat(image, "C", 1) != volume_fat(image, "C", 2):
        raise AssertionError("C: FAT copies are not synchronized")
    fat = volume_fat(image, "C", 1)
    root = root_entries(image, "C")
    work = find_entry(root, b"WORK       ")
    if read_file(image, fat, find_entry(root, b"ROOT    TXT"), "C") != b"Root data survives on C":
        raise AssertionError("C: root WRITE failed")
    work_cluster = int.from_bytes(work[26:28], "little")
    work_files = directory_entries(image, fat, work_cluster, "C")
    renamed = find_entry(work_files, b"RENAMED TXT")
    copied_big = find_entry(work_files, b"BIG     COM")
    if read_file(image, fat, renamed, "C") != b"C drive mixed data":
        raise AssertionError("C: WRITE/REN did not preserve the file payload")
    if read_file(image, fat, copied_big, "C") != big_payload:
        raise AssertionError("C: COPY did not preserve the multi-cluster program")

    type_screen, type_stats = run_shell(
        floppy_path,
        kernel,
        ["TYPE C:\\BIG.COM"],
        hard_disk_path=hard_disk_path,
    )
    if "SECOND-C-SECTOR" not in type_screen:
        raise AssertionError(f"TYPE did not read C:'s second sector in a cluster:\n{type_screen}")
    if type_stats["edd_reads"] == 0:
        raise AssertionError("TYPE from C: did not use EDD reads")

    # Exercise all 32 directory entries in a C: cluster, then force chain growth.
    many_commands = ["MD C:\\MANY"] + [
        f"WRITE C:\\MANY\\F{index:02d}.TXT c-file-{index:02d}" for index in range(33)
    ]
    many_commands += [
        "DEL C:\\MANY\\F00.TXT",
        "WRITE C:\\MANY\\NEW.TXT reused-c-slot",
    ]
    _, many_stats = run_shell(
        floppy_path,
        kernel,
        many_commands,
        hard_disk_path=hard_disk_path,
    )
    if many_stats["edd_writes"] == 0:
        raise AssertionError("C: directory growth did not use EDD writes")
    image = hard_disk_path.read_bytes()
    fat = assert_fats_synced(image, "C")
    many = find_entry(root_entries(image, "C"), b"MANY       ")
    many_cluster = int.from_bytes(many[26:28], "little")
    chain = []
    cluster = many_cluster
    while 2 <= cluster <= layout["max_cluster"] and cluster not in chain:
        chain.append(cluster)
        cluster = fat12_entry(fat, cluster)
        if cluster >= 0x0FF8:
            break
    if len(chain) < 2:
        raise AssertionError("C: subdirectory did not grow beyond its 2-sector cluster")
    many_files = directory_entries(image, fat, many_cluster, "C")
    names = {entry[:11] for entry in many_files}
    if b"F00     TXT" in names or b"NEW     TXT" not in names:
        raise AssertionError("C: directory did not reuse a deleted entry")
    if read_file(image, fat, find_entry(many_files, b"NEW     TXT"), "C") != b"reused-c-slot":
        raise AssertionError("C: reused directory slot has incorrect file data")

    # Cross-drive REN remains unsupported and must not alter either volume.
    before_a = floppy_path.read_bytes()
    before_c = hard_disk_path.read_bytes()
    cross_screen, _ = run_shell(
        floppy_path,
        kernel,
        ["REN A:\\HELLO.COM C:\\SHOULD.COM"],
        hard_disk_path=hard_disk_path,
    )
    if "Cross-drive REN is not supported" not in cross_screen:
        raise AssertionError(f"cross-drive REN was not rejected safely: {cross_screen}")
    if floppy_path.read_bytes() != before_a or hard_disk_path.read_bytes() != before_c:
        raise AssertionError("rejected cross-drive REN modified a volume")


def test_cross_drive_copy(
    kernel: bytes, hello: Path, big_program: Path, temp: Path
) -> None:
    floppy_path = temp / "cross-copy-a.img"
    hard_disk_path = temp / "cross-copy-c.img"
    wide_file = temp / "WIDE.BIN"
    wide_payload = bytes((index * 37 + 11) % 251 for index in range(180 * 1024))
    wide_file.write_bytes(wide_payload)
    wide_c_file = temp / "WIDEC.BIN"
    wide_c_payload = bytes((index * 19 + 7) % 251 for index in range(360 * 1024))
    wide_c_file.write_bytes(wide_c_payload)
    build_image(floppy_path, "A", [hello, big_program], [wide_file])
    build_image(hard_disk_path, "C", [hello], [wide_c_file])
    big_payload = big_program.read_bytes()

    screen, stats = run_shell(
        floppy_path,
        kernel,
        [
            "MD C:\\WORK",
            "cd C:\\WORK",
            "WRITE BIG.BIN stale destination data",
            "COPY A:\\BIG.COM BIG.BIN",
            "COPY A:\\HELLO.COM C:\\WORK\\",
            "COPY A:\\WIDE.BIN C:\\WORK\\WIDE.BIN",
            "cd A:\\",
            "COPY C:\\WORK\\BIG.BIN A:\\BIGBACK.BIN",
            "COPY C:\\WIDEC.BIN A:\\CWIDE.BIN",
        ],
        hard_disk_path=hard_disk_path,
    )
    if "Current directory: C:\\WORK" not in screen:
        raise AssertionError(f"CD did not switch to a directory on C: {screen}")
    if stats["chs_writes"] == 0 or stats["edd_writes"] == 0:
        raise AssertionError(f"cross-drive COPY did not write through both BIOS paths: {stats}")

    image_a = floppy_path.read_bytes()
    image_c = hard_disk_path.read_bytes()
    fat_a = assert_fats_synced(image_a, "A")
    fat_c = assert_fats_synced(image_c, "C")
    root_a = root_entries(image_a, "A")
    root_c = root_entries(image_c, "C")
    work = find_entry(root_c, b"WORK       ")
    work_cluster = int.from_bytes(work[26:28], "little")
    work_files = directory_entries(image_c, fat_c, work_cluster, "C")
    copied_big = find_entry(work_files, b"BIG     BIN")
    copied_hello = find_entry(work_files, b"HELLO   COM")
    copied_wide = find_entry(work_files, b"WIDE    BIN")
    round_trip = find_entry(root_a, b"BIGBACK BIN")
    wide_round_trip = find_entry(root_a, b"CWIDE   BIN")
    source_big = find_entry(root_a, b"BIG     COM")
    source_wide_c = find_entry(root_c, b"WIDEC   BIN")
    if read_file(image_c, fat_c, copied_big, "C") != big_payload:
        raise AssertionError("A: to C: COPY did not preserve the multi-cluster payload")
    if read_file(image_c, fat_c, copied_hello, "C") != hello.read_bytes():
        raise AssertionError("COPY to a cross-drive directory path lost HELLO.COM")
    if read_file(image_c, fat_c, copied_wide, "C") != wide_payload:
        raise AssertionError("cross-drive COPY failed across an A: FAT-sector boundary")
    if read_file(image_a, fat_a, round_trip, "A") != big_payload:
        raise AssertionError("C: to A: COPY did not handle different cluster sizes")
    if read_file(image_a, fat_a, wide_round_trip, "A") != wide_c_payload:
        raise AssertionError("cross-drive COPY failed across a C: FAT-sector boundary")
    if read_file(image_c, fat_c, source_wide_c, "C") != wide_c_payload:
        raise AssertionError("cross-drive COPY modified its C: source file")
    if read_file(image_a, fat_a, source_big, "A") != big_payload:
        raise AssertionError("cross-drive COPY modified its source file")


def test_commander(kernel: bytes, hello: Path, vc: Path, temp: Path) -> None:
    floppy_path = temp / "commander-a.img"
    hard_disk_path = temp / "commander-c.img"
    build_image(floppy_path, "A", [hello, vc])
    build_image(hard_disk_path, "C", [hello])

    key_words = [
        0x0009,  # Tab: right panel
        0x3C00,  # F2: change C: to A:
        0x5000,
        0x5000,  # Down twice to DEST
        0x1C0D,  # Enter: open DEST
        0x0008,  # Backspace: return to A: root
        0x5000,
        0x5000,
        0x1C0D,  # Reopen DEST
        0x0009,  # Tab: left panel
        0x3F00,  # F5: copy selected file to the right panel
        0x1C00,  # Dismiss copy result
        0x4100,  # F7: create NEW
        ord("N"),
        ord("E"),
        ord("W"),
        0x000D,
        0x1C00,  # Dismiss mkdir result
        0x4000,  # F6: rename HELLO.COM
        *map(ord, "RENAMED.COM"),
        0x000D,
        0x1C00,  # Dismiss rename result
        0x4200,  # F8: delete the renamed file
        ord("Y"),
        0x1C00,  # Dismiss delete result
        0x4400,  # F10: return to the shell
    ]
    screen, stats = run_shell(
        floppy_path,
        kernel,
        ["MD DEST", "VC"],
        hard_disk_path=hard_disk_path,
        extra_key_words=key_words,
    )
    for expected in ("MYSCREEN COMMANDER", "A:\\DEST", "NEW"):
        if expected not in screen:
            raise AssertionError(f"Commander screen is missing {expected!r}:\\n{screen}")
    if stats["chs_writes"] == 0 or stats["edd_reads"] == 0:
        raise AssertionError(f"Commander did not exercise CHS and EDD paths: {stats}")

    image = floppy_path.read_bytes()
    fat = assert_fats_synced(image, "A")
    root = root_entries(image, "A")
    destination = find_entry(root, b"DEST       ")
    new_directory = find_entry(root, b"NEW        ")
    if any(entry[:11] in (b"HELLO   COM", b"RENAMED COM") for entry in root):
        raise AssertionError("Commander F6/F8 did not rename and delete the selected file")
    if not (destination[11] & 0x10 and new_directory[11] & 0x10):
        raise AssertionError("Commander F7 did not create the requested directory")
    destination_cluster = int.from_bytes(destination[26:28], "little")
    copied_entries = directory_entries(image, fat, destination_cluster, "A")
    copied_hello = find_entry(copied_entries, b"HELLO   COM")
    if read_file(image, fat, copied_hello, "A") != hello.read_bytes():
        raise AssertionError("Commander F5 did not copy the complete selected file")


def test_commander_cross_drive_copy(
    kernel: bytes, hello: Path, vc: Path, temp: Path
) -> None:
    floppy_path = temp / "commander-cross-a.img"
    hard_disk_path = temp / "commander-cross-c.img"
    build_image(floppy_path, "A", [hello, vc])
    build_image(hard_disk_path, "C", [vc])

    screen, stats = run_shell(
        floppy_path,
        kernel,
        ["VC"],
        hard_disk_path=hard_disk_path,
        extra_key_words=[0x3F00, 0x1C00, 0x4400],  # F5, dismiss result, exit
    )
    if "MYSCREEN COMMANDER" not in screen:
        raise AssertionError(f"Commander did not run its cross-drive copy: {screen}")
    if stats["edd_writes"] == 0 or stats["chs_reads"] == 0:
        raise AssertionError(f"Commander F5 did not copy from A: to C:: {stats}")

    image_a = floppy_path.read_bytes()
    image_c = hard_disk_path.read_bytes()
    fat_a = assert_fats_synced(image_a, "A")
    fat_c = assert_fats_synced(image_c, "C")
    source = find_entry(root_entries(image_a, "A"), b"HELLO   COM")
    destination = find_entry(root_entries(image_c, "C"), b"HELLO   COM")
    if read_file(image_a, fat_a, source, "A") != hello.read_bytes():
        raise AssertionError("Commander F5 changed the source on A:")
    if read_file(image_c, fat_c, destination, "C") != hello.read_bytes():
        raise AssertionError("Commander F5 did not copy the selected file to C:")


def test_install_and_c_boot(
    kernel: bytes, hello: Path, big_program: Path, temp: Path
) -> None:
    floppy_path = temp / "install-source-a.img"
    hard_disk_path = temp / "prepared-c.img"
    build_image(floppy_path, "A", [hello])
    build_image(hard_disk_path, "C", [hello, big_program])

    prepared = bytearray(hard_disk_path.read_bytes())
    source_image = floppy_path.read_bytes()
    saved_bpb = bytes(prepared[3:62])
    saved_data_area = bytes(prepared[BOOT_RESERVED_SECTORS * SECTOR_SIZE :])
    # Make the prepared target's executable regions unmistakably different.
    prepared[0:3] = b"\xFA\xF4\xEB"
    prepared[62:510] = bytes((index * 29 + 7) & 0xFF for index in range(448))
    prepared[510:512] = b"\x55\xAA"
    for sector in range(1, BOOT_RESERVED_SECTORS):
        start = sector * SECTOR_SIZE
        prepared[start : start + SECTOR_SIZE] = bytes([0x30 + sector % 190]) * SECTOR_SIZE
    hard_disk_path.write_bytes(prepared)

    install_screen, install_stats = run_shell(
        floppy_path,
        kernel,
        ["INSTALL C:"],
        hard_disk_path=hard_disk_path,
    )
    if "Installed MYSCREEN boot code and kernel on C:" not in install_screen:
        raise AssertionError(f"INSTALL C: did not report success:\n{install_screen}")
    if install_stats["edd_reads"] == 0 or install_stats["edd_writes"] < BOOT_RESERVED_SECTORS:
        raise AssertionError(f"INSTALL C: did not transfer reserved sectors through EDD: {install_stats}")

    installed = hard_disk_path.read_bytes()
    if installed[3:62] != saved_bpb:
        raise AssertionError("INSTALL C: changed the target BPB")
    if installed[0:3] != source_image[0:3] or installed[62:512] != source_image[62:512]:
        raise AssertionError("INSTALL C: did not install boot code while preserving BPB/signature")
    kernel_end = BOOT_RESERVED_SECTORS * SECTOR_SIZE
    if installed[SECTOR_SIZE:kernel_end] != source_image[SECTOR_SIZE:kernel_end]:
        raise AssertionError("INSTALL C: did not copy all 64 reserved kernel sectors")
    if installed[kernel_end:] != saved_data_area:
        raise AssertionError("INSTALL C: modified FATs, root directory, or file data")

    boot_screen, boot_stats = run_shell(
        floppy_path,
        kernel,
        ["DIR"],
        hard_disk_path=hard_disk_path,
        boot_drive=0x80,
        boot=True,
    )
    if "Directory of C:\\" not in boot_screen or "HELLO.COM" not in boot_screen:
        raise AssertionError(f"installed C: image did not boot into its FAT12 shell:\n{boot_screen}")
    if boot_stats["edd_reads"] < BOOT_KERNEL_SECTORS:
        raise AssertionError(f"C: bootloader did not load reserved sectors with EDD: {boot_stats}")

    # An incompatible BPB must be rejected without touching the prepared disk.
    invalid_path = temp / "invalid-c.img"
    invalid = bytearray(hard_disk_path.read_bytes())
    invalid[13] = 1
    invalid_path.write_bytes(invalid)
    before_invalid = invalid_path.read_bytes()
    invalid_screen, _ = run_shell(
        floppy_path,
        kernel,
        ["INSTALL C:"],
        hard_disk_path=invalid_path,
    )
    if "required FAT12 layout" not in invalid_screen:
        raise AssertionError(f"INSTALL C: did not reject an incompatible BPB:\n{invalid_screen}")
    if invalid_path.read_bytes() != before_invalid:
        raise AssertionError("INSTALL C: modified the target with an incompatible BPB")


def main() -> None:
    build = ROOT / "build"
    kernel = (build / "kernel.bin").read_bytes()
    if len(kernel) > BOOT_KERNEL_SECTORS * SECTOR_SIZE:
        raise AssertionError("kernel exceeds the bootloader's 64-sector reserved area")

    with tempfile.TemporaryDirectory(prefix="myscreen-fat12-test-") as temporary:
        temp = Path(temporary)
        hello = build / "HELLO.COM"
        vc = build / "VC.COM"
        desktop = build / "DESKTOP.COM"
        big_program = temp / "BIG.COM"
        # Put a marker in sector two so TYPE must traverse both sectors of C:'s
        # first 2-sector cluster, not just the first data sector.
        big_payload = b"A" * 512 + b"SECOND-C-SECTOR" + b"B" * (1800 - 512 - len(b"SECOND-C-SECTOR"))
        big_program.write_bytes(big_payload)
        test_floppy = temp / "filesystem-a.img"
        build_image(test_floppy, "A", [hello, big_program])

        test_desktop_autostart_and_nested_app(kernel, hello, vc, desktop, temp)
        test_desktop_autostart_from_c(kernel, hello, vc, desktop, temp)
        test_floppy_filesystem(kernel, hello, big_program, temp)
        test_hard_disk_filesystem(kernel, hello, big_program, test_floppy, temp)
        test_cross_drive_copy(kernel, hello, big_program, temp)
        test_commander(kernel, hello, vc, temp)
        test_commander_cross_drive_copy(kernel, hello, vc, temp)
        test_install_and_c_boot(kernel, hello, big_program, temp)

    print("VGA desktop, nested COM apps, FAT12 A:/C: paths, Commander, install, and boot tests passed.")


if __name__ == "__main__":
    main()
