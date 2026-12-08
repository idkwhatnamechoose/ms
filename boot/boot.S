.intel_syntax noprefix
.code16
.section .text
.global _start

# Standard FAT12 BPB at offsets 3..61. Keep the first jump exactly three bytes.
_start:
    .byte 0xEB, 0x3C, 0x90
    .ascii "MYSCREEN"
    .word 512                 # bytes per sector
    .byte 1                   # sectors per cluster
    .word 65                  # reserved sectors: boot + 64 kernel sectors
    .byte 2                   # FAT copies
    .word 224                  # root directory entries
    .word 2880                 # total sectors on a 1.44 MB floppy
    .byte 0xF0                 # media descriptor
    .word 9                    # sectors per FAT
    .word 18                   # sectors per track
    .word 2                    # heads
    .long 0                    # hidden sectors
    .long 0                    # total sectors (32-bit, unused)
    .byte 0                    # BIOS drive number (runtime value is in DL)
    .byte 0                    # reserved
    .byte 0x29                 # extended boot signature
    .long 0x4D595343           # volume serial
    .ascii "MYSCREEN OS"       # volume label (11 bytes)
    .ascii "FAT12   "           # file system type

boot_start:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x7C00
    cld
    sti

    mov byte ptr [boot_drive], dl
    mov si, OFFSET FLAT:boot_msg
    call bios_puts

    # Read 64 kernel sectors (LBA 1..64) into 0000:8000. These are inside
    # the 65 reserved sectors and do not overlap either FAT or the root dir.
    mov word ptr [load_offset], 0x8000
    mov byte ptr [cylinder], 0
    mov byte ptr [head], 0
    mov byte ptr [sector], 2
    mov byte ptr [sectors_left], 64

read_sector:
    mov byte ptr [retry_count], 3
try_read:
    cmp byte ptr [boot_drive], 0x80
    jb try_read_floppy

    # Hard disks use BIOS EDD LBA reads; a one-sector DAP transfer avoids
    # relying on the disk's translated CHS geometry.
    mov byte ptr [disk_packet], 0x10
    mov byte ptr [disk_packet + 1], 0
    mov word ptr [disk_packet + 2], 1
    mov bx, word ptr [load_offset]
    mov word ptr [disk_packet + 4], bx
    mov word ptr [disk_packet + 6], 0
    mov ax, word ptr [load_lba]
    mov word ptr [disk_packet + 8], ax
    mov word ptr [disk_packet + 10], 0
    mov dword ptr [disk_packet + 12], 0
    mov si, OFFSET FLAT:disk_packet
    mov dl, byte ptr [boot_drive]
    mov ah, 0x42
    int 0x13
    jnc read_ok
    jmp read_failed

try_read_floppy:
    xor ax, ax
    mov es, ax
    mov bx, word ptr [load_offset]
    mov ax, 0x0201
    mov ch, byte ptr [cylinder]
    mov cl, byte ptr [sector]
    mov dh, byte ptr [head]
    mov dl, byte ptr [boot_drive]
    int 0x13
    jnc read_ok

read_failed:
    # Reset the disk controller and retry this sector up to three times.
    xor ax, ax
    mov dl, byte ptr [boot_drive]
    int 0x13
    dec byte ptr [retry_count]
    jnz try_read

    mov si, OFFSET FLAT:disk_error
    call bios_puts
halt:
    cli
    hlt
    jmp halt

read_ok:
    add word ptr [load_offset], 512
    inc word ptr [load_lba]
    inc byte ptr [sector]
    cmp byte ptr [sector], 19
    jb sector_ready
    mov byte ptr [sector], 1
    inc byte ptr [head]
    cmp byte ptr [head], 2
    jb sector_ready
    mov byte ptr [head], 0
    inc byte ptr [cylinder]
sector_ready:
    dec byte ptr [sectors_left]
    jnz read_sector

    # The BIOS parameter block is static; restore the boot drive for kernel FS I/O.
    mov dl, byte ptr [boot_drive]
    .byte 0xEA
    .word 0x8000
    .word 0x0000

bios_puts:
    lodsb
    test al, al
    jz bios_puts_done
    mov ah, 0x0E
    mov bx, 0x0007
    int 0x10
    jmp bios_puts
bios_puts_done:
    ret

boot_msg:
    .asciz "MYSCREEN: loading kernel...\r\n"
disk_error:
    .asciz "MYSCREEN: disk read failed. Halted.\r\n"

boot_drive:  .byte 0
cylinder:    .byte 0
head:        .byte 0
sector:      .byte 0
sectors_left:.byte 0
retry_count: .byte 0
load_offset: .word 0
load_lba:    .word 1
disk_packet: .byte 0x10, 0
              .word 1, 0, 0, 1, 0, 0, 0

.org 510
.word 0xAA55
