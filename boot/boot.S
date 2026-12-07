.intel_syntax noprefix
.code16
.section .text
.global _start

# BIOS loads this sector at physical address 0x7c00. Normalize CS first,
# because some BIOSes enter as 0000:7c00 and others as 07c0:0000.
_start:
    .byte 0xEA
    .word boot_start
    .word 0x0000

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

    # Read 64 sectors after the boot sector into 0000:8000.
    # The image is a standard 1.44 MB floppy; read one sector at a time so
    # BIOS calls never cross a track or a 64 KiB DMA boundary.
    mov word ptr [load_offset], 0x8000
    mov byte ptr [cylinder], 0
    mov byte ptr [head], 0
    mov byte ptr [sector], 2
    mov byte ptr [sectors_left], 64

read_sector:
    mov byte ptr [retry_count], 3
try_read:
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

    # Transfer control to the 16-bit kernel at 0000:8000.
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

.org 510
.word 0xAA55
