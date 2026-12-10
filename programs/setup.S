.intel_syntax noprefix
.code16
.global _start

.equ A_FAT1_LBA, 65
.equ A_FAT2_LBA, 74
.equ A_ROOT_LBA, 83
.equ A_DATA_LBA, 97
.equ A_FAT_SECTORS, 9
.equ A_MAX_CLUSTER, 2784
.equ C_TOTAL_SECTORS, 8192
.equ C_RESERVED_SECTORS, 65
.equ SECTOR_SIZE, 512
.equ MANIFEST_SIZE, 18

_start:
    jmp setup_start

setup_start:
    cli
    mov ax, cs
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0xFFFE
    sti
    cld

    mov byte ptr [setup_mode], 0
    mov byte ptr [expected_disk_count], 0
    mov word ptr [expected_start_sector], 0
    mov byte ptr [disk_number], 1

    mov dx, OFFSET FLAT:message_title
    call puts
    mov dx, OFFSET FLAT:message_preserve_option
    call puts
    mov dx, OFFSET FLAT:message_format_option
    call puts

choose_mode:
    mov dx, OFFSET FLAT:message_choice_prompt
    call puts
    call read_line
    cmp byte ptr [input_buffer], '1'
    jne choose_check_format
    cmp byte ptr [input_buffer + 1], 0
    je choose_preserve
    jmp choose_invalid
choose_check_format:
    cmp byte ptr [input_buffer], '2'
    jne choose_check_quit
    cmp byte ptr [input_buffer + 1], 0
    je choose_format
    jmp choose_invalid
choose_check_quit:
    cmp byte ptr [input_buffer], 'Q'
    je setup_cancelled
choose_invalid:
    mov dx, OFFSET FLAT:message_invalid_choice
    call puts
    jmp choose_mode

choose_preserve:
    mov byte ptr [setup_mode], 0
    jmp setup_begin

choose_format:
    mov byte ptr [setup_mode], 1
    mov dx, OFFSET FLAT:message_erase_warning
    call puts
    call read_line
    cmp byte ptr [input_buffer], 'E'
    jne setup_cancelled
    cmp byte ptr [input_buffer + 1], 'R'
    jne setup_cancelled
    cmp byte ptr [input_buffer + 2], 'A'
    jne setup_cancelled
    cmp byte ptr [input_buffer + 3], 'S'
    jne setup_cancelled
    cmp byte ptr [input_buffer + 4], 'E'
    jne setup_cancelled
    cmp byte ptr [input_buffer + 5], 0
    jne setup_cancelled

setup_begin:
    call validate_target
    jc setup_target_error

    mov dx, OFFSET FLAT:message_target_ready
    call puts
    mov byte ptr [disk_number], 1
    mov byte ptr [expected_disk_count], 0
    mov word ptr [expected_start_sector], 0

setup_disk_loop:
    cmp byte ptr [disk_number], 1
    je setup_load_disk
    call prompt_for_disk
    jc setup_cancelled

setup_load_disk:
    call load_media_info
    jc setup_bad_manifest
    call verify_payload_checksum
    jc setup_bad_checksum
    call install_current_chunk
    jc setup_install_error

    cmp byte ptr [setup_mode], 0
    je setup_preserve_done

    mov ax, word ptr [expected_start_sector]
    add ax, word ptr [media_sector_count]
    jc setup_bad_manifest
    mov word ptr [expected_start_sector], ax
    mov al, byte ptr [disk_number]
    cmp al, byte ptr [expected_disk_count]
    je setup_all_disks_done
    inc byte ptr [disk_number]
    jmp setup_disk_loop

setup_bad_manifest:
    mov dx, OFFSET FLAT:message_bad_manifest
    call puts
    call prompt_for_disk
    jc setup_cancelled
    jmp setup_load_disk

setup_bad_checksum:
    mov dx, OFFSET FLAT:message_bad_checksum
    call puts
    call prompt_for_disk
    jc setup_cancelled
    jmp setup_load_disk

setup_install_error:
    mov dx, OFFSET FLAT:message_install_error
    call puts
    call prompt_for_disk
    jc setup_cancelled
    jmp setup_load_disk

setup_all_disks_done:
    cmp word ptr [expected_start_sector], C_TOTAL_SECTORS
    jne setup_bad_manifest
    mov dx, OFFSET FLAT:message_format_complete
    call puts
    jmp setup_exit

setup_preserve_done:
    # Keep preserved installs aligned with 0.8.0's auto-start desktop.
    mov dx, OFFSET FLAT:command_update_desktop
    mov ah, 0xE1
    int 0x21
    mov dx, OFFSET FLAT:message_preserve_complete
    call puts
    jmp setup_exit

setup_target_error:
    cmp byte ptr [setup_mode], 0
    jne setup_format_target_error
    mov dx, OFFSET FLAT:message_preserve_target_invalid
    call puts
    jmp setup_exit
setup_format_target_error:
    mov dx, OFFSET FLAT:message_format_target_invalid
    call puts
    jmp setup_exit

setup_cancelled:
    mov dx, OFFSET FLAT:message_cancelled
    call puts
    cmp byte ptr [install_started], 1
    jne setup_exit
    mov dx, OFFSET FLAT:message_cancelled_format_note
    call puts

setup_exit:
    mov ax, 0x4C00
    int 0x21

# Read an editable, uppercase line from BIOS keyboard into input_buffer.
read_line:
    mov byte ptr [input_length], 0
    mov byte ptr [input_buffer], 0
read_line_key:
    xor ah, ah
    int 0x16
    cmp al, 0x0D
    je read_line_done
    cmp al, 0x1B
    je read_line_done
    cmp al, 0x08
    je read_line_backspace
    cmp al, 'a'
    jb read_line_case_done
    cmp al, 'z'
    ja read_line_case_done
    sub al, 0x20
read_line_case_done:
    cmp al, 0x20
    jb read_line_key
    cmp al, 0x7E
    ja read_line_key
    cmp byte ptr [input_length], 15
    jae read_line_key
    mov bl, byte ptr [input_length]
    xor bh, bh
    mov di, OFFSET FLAT:input_buffer
    add di, bx
    mov byte ptr [di], al
    inc di
    mov byte ptr [di], 0
    inc byte ptr [input_length]
    mov dl, al
    mov ah, 0x02
    int 0x21
    jmp read_line_key

read_line_backspace:
    cmp byte ptr [input_length], 0
    je read_line_key
    dec byte ptr [input_length]
    mov bl, byte ptr [input_length]
    xor bh, bh
    mov di, OFFSET FLAT:input_buffer
    add di, bx
    mov byte ptr [di], 0
    mov dl, 0x08
    mov ah, 0x02
    int 0x21
    jmp read_line_key

read_line_done:
    mov dx, OFFSET FLAT:message_newline
    call puts
    ret

# Print a DOS '$'-terminated string at DS:DX.
puts:
    mov ah, 0x09
    int 0x21
    ret

# AL = printable character.
put_char:
    mov dl, al
    mov ah, 0x02
    int 0x21
    ret

prompt_for_disk:
    mov dx, OFFSET FLAT:message_insert_disk
    call puts
    mov al, byte ptr [disk_number]
    add al, '0'
    call put_char
    mov dx, OFFSET FLAT:message_of_disk
    call puts
    mov al, byte ptr [expected_disk_count]
    add al, '0'
    call put_char
    mov dx, OFFSET FLAT:message_insert_suffix
    call puts
    call read_line
    cmp byte ptr [input_buffer], 'Q'
    je prompt_for_disk_cancel
    clc
    ret
prompt_for_disk_cancel:
    stc
    ret

# Check EDD support and prove that C: has at least 8192 readable sectors.
validate_target:
    mov bx, 0x55AA
    mov dl, 0x80
    mov ah, 0x41
    int 0x13
    jc validate_target_error
    cmp bx, 0xAA55
    jne validate_target_error
    test cx, 1
    jz validate_target_error

    cmp byte ptr [setup_mode], 0
    je validate_preserve_target
    mov ax, C_TOTAL_SECTORS - 1
    mov byte ptr [io_drive], 0x80
    mov byte ptr [io_operation], 0
    mov word ptr [io_buffer_offset], OFFSET FLAT:verify_buffer
    mov word ptr [io_lba], ax
    call disk_transfer
    jc validate_target_error
    clc
    ret

validate_preserve_target:
    xor ax, ax
    mov byte ptr [io_drive], 0x80
    mov byte ptr [io_operation], 0
    mov word ptr [io_buffer_offset], OFFSET FLAT:verify_buffer
    mov word ptr [io_lba], ax
    call disk_transfer
    jc validate_target_error
    cmp word ptr [verify_buffer + 11], 512
    jne validate_target_error
    cmp byte ptr [verify_buffer + 13], 2
    jne validate_target_error
    cmp word ptr [verify_buffer + 14], C_RESERVED_SECTORS
    jne validate_target_error
    cmp byte ptr [verify_buffer + 16], 2
    jne validate_target_error
    cmp word ptr [verify_buffer + 17], 224
    jne validate_target_error
    cmp word ptr [verify_buffer + 19], C_TOTAL_SECTORS
    jne validate_target_error
    cmp byte ptr [verify_buffer + 21], 0xF8
    jne validate_target_error
    cmp word ptr [verify_buffer + 22], 12
    jne validate_target_error
    cmp word ptr [verify_buffer + 510], 0xAA55
    jne validate_target_error

    mov ax, A_FAT1_LBA
    mov byte ptr [io_drive], 0x80
    mov byte ptr [io_operation], 0
    mov word ptr [io_buffer_offset], OFFSET FLAT:verify_buffer
    mov word ptr [io_lba], ax
    call disk_transfer
    jc validate_target_error
    cmp byte ptr [verify_buffer], 0xF8
    jne validate_target_error
    cmp word ptr [verify_buffer + 1], 0xFFFF
    jne validate_target_error
    clc
    ret

validate_target_error:
    stc
    ret

# Load and validate the A: FAT copies, root directory, and per-disk manifest.
load_media_info:
    # Confirm that the inserted media is a standard 1.44 MiB FAT12 floppy.
    xor ax, ax
    call read_a_sector
    jc load_media_info_error
    cmp word ptr [io_buffer + 11], 512
    jne load_media_info_error
    cmp byte ptr [io_buffer + 13], 1
    jne load_media_info_error
    cmp word ptr [io_buffer + 14], 65
    jne load_media_info_error
    cmp byte ptr [io_buffer + 16], 2
    jne load_media_info_error
    cmp word ptr [io_buffer + 17], 224
    jne load_media_info_error
    cmp word ptr [io_buffer + 19], 2880
    jne load_media_info_error
    cmp byte ptr [io_buffer + 21], 0xF0
    jne load_media_info_error
    cmp word ptr [io_buffer + 22], 9
    jne load_media_info_error
    cmp word ptr [io_buffer + 510], 0xAA55
    jne load_media_info_error

    mov word ptr [fat_copy_lba], A_FAT1_LBA
    mov di, OFFSET FLAT:fat_buffer
    mov cx, A_FAT_SECTORS
load_fat1_loop:
    mov ax, word ptr [fat_copy_lba]
    call read_a_sector
    jc load_media_info_error
    mov si, OFFSET FLAT:io_buffer
    push cx
    mov cx, 256
    rep movsw
    pop cx
    inc word ptr [fat_copy_lba]
    loop load_fat1_loop

    cmp byte ptr [fat_buffer], 0xF0
    jne load_media_info_error
    cmp word ptr [fat_buffer + 1], 0xFFFF
    jne load_media_info_error

    mov word ptr [fat_copy_lba], A_FAT2_LBA
    mov di, OFFSET FLAT:fat_buffer
    mov cx, A_FAT_SECTORS
load_fat2_loop:
    mov ax, word ptr [fat_copy_lba]
    call read_a_sector
    jc load_media_info_error
    mov si, OFFSET FLAT:io_buffer
    push cx
    mov cx, 256
    repe cmpsw
    pop cx
    jne load_media_info_error
    inc word ptr [fat_copy_lba]
    loop load_fat2_loop

    mov ax, A_ROOT_LBA
    call read_a_sector
    jc load_media_info_error
    mov byte ptr [cimg_found], 0
    mov byte ptr [manifest_found], 0
    mov si, OFFSET FLAT:io_buffer
    mov cx, 16
load_root_loop:
    cmp byte ptr [si], 0
    je load_root_done
    cmp byte ptr [si], 0xE5
    je load_root_next
    push cx
    push si
    mov di, OFFSET FLAT:name_cimg
    mov cx, 11
    repe cmpsb
    pop si
    pop cx
    je load_root_cimg
    push cx
    push si
    mov di, OFFSET FLAT:name_manifest
    mov cx, 11
    repe cmpsb
    pop si
    pop cx
    je load_root_manifest
load_root_next:
    add si, 32
    loop load_root_loop
load_root_done:
    cmp byte ptr [cimg_found], 1
    jne load_media_info_error
    cmp byte ptr [manifest_found], 1
    jne load_media_info_error
    cmp word ptr [manifest_file_size], MANIFEST_SIZE
    jb load_media_info_error

    mov ax, word ptr [manifest_cluster]
    cmp ax, 2
    jb load_media_info_error
    cmp ax, A_MAX_CLUSTER
    ja load_media_info_error
    sub ax, 2
    add ax, A_DATA_LBA
    call read_a_sector
    jc load_media_info_error

    cmp dword ptr [io_buffer], 0x4E49534D  # "MSIN"
    jne load_media_info_error
    cmp byte ptr [io_buffer + 4], 1
    jne load_media_info_error
    mov al, byte ptr [io_buffer + 5]
    cmp al, byte ptr [disk_number]
    jne load_media_info_error
    cmp word ptr [io_buffer + 8], C_TOTAL_SECTORS
    jne load_media_info_error
    mov ax, word ptr [io_buffer + 10]
    cmp ax, word ptr [expected_start_sector]
    jne load_media_info_error
    mov ax, word ptr [io_buffer + 12]
    test ax, ax
    jz load_media_info_error
    mov word ptr [media_sector_count], ax
    mov ax, word ptr [io_buffer + 10]
    add ax, word ptr [media_sector_count]
    jc load_media_info_error
    cmp ax, C_TOTAL_SECTORS
    ja load_media_info_error
    mov word ptr [manifest_end_sector], ax

    mov al, byte ptr [io_buffer + 6]
    test al, al
    jz load_media_info_error
    cmp byte ptr [expected_disk_count], 0
    jne load_media_count_known
    mov byte ptr [expected_disk_count], al
load_media_count_known:
    cmp al, byte ptr [expected_disk_count]
    jne load_media_info_error
    cmp byte ptr [disk_number], al
    je load_media_last_disk
    jb load_media_nonfinal_disk
    jmp load_media_info_error
load_media_nonfinal_disk:
    cmp word ptr [manifest_end_sector], C_TOTAL_SECTORS
    jae load_media_info_error
    jmp load_media_geometry_done
load_media_last_disk:
    cmp word ptr [manifest_end_sector], C_TOTAL_SECTORS
    jne load_media_info_error
load_media_geometry_done:

    mov ax, word ptr [cimg_file_size_low]
    mov dx, word ptr [media_sector_count]
    shl dx, 9
    mov bx, word ptr [media_sector_count]
    shr bx, 7
    cmp ax, dx
    jne load_media_info_error
    mov ax, word ptr [cimg_file_size_high]
    cmp ax, bx
    jne load_media_info_error
    mov ax, word ptr [cimg_first_cluster]
    cmp ax, 2
    jb load_media_info_error
    cmp ax, A_MAX_CLUSTER
    ja load_media_info_error

    mov ax, word ptr [io_buffer + 14]
    mov word ptr [manifest_sum_low], ax
    mov ax, word ptr [io_buffer + 16]
    mov word ptr [manifest_sum_high], ax
    clc
    ret

load_root_cimg:
    mov byte ptr [cimg_found], 1
    mov ax, word ptr [si + 26]
    mov word ptr [cimg_first_cluster], ax
    mov ax, word ptr [si + 28]
    mov word ptr [cimg_file_size_low], ax
    mov ax, word ptr [si + 30]
    mov word ptr [cimg_file_size_high], ax
    jmp load_root_next

load_root_manifest:
    cmp word ptr [si + 30], 0
    jne load_media_info_error
    mov byte ptr [manifest_found], 1
    mov ax, word ptr [si + 26]
    mov word ptr [manifest_cluster], ax
    mov ax, word ptr [si + 28]
    mov word ptr [manifest_file_size], ax
    jmp load_root_next

load_media_info_error:
    stc
    ret

# Verify the complete chunk's additive 32-bit sum of little-endian words.
verify_payload_checksum:
    mov word ptr [checksum_low], 0
    mov word ptr [checksum_high], 0
    mov word ptr [sectors_remaining], 0
    mov ax, word ptr [media_sector_count]
    mov word ptr [sectors_remaining], ax
    mov ax, word ptr [cimg_first_cluster]
    mov word ptr [source_cluster], ax

verify_payload_sector:
    mov ax, word ptr [source_cluster]
    call source_cluster_lba
    call read_a_sector
    jc verify_payload_error

    mov si, OFFSET FLAT:io_buffer
    mov cx, 256
verify_payload_sum_loop:
    lodsw
    add word ptr [checksum_low], ax
    adc word ptr [checksum_high], 0
    loop verify_payload_sum_loop

    dec word ptr [sectors_remaining]
    jz verify_payload_last_cluster
    mov ax, word ptr [source_cluster]
    call fat12_next_cluster
    cmp ax, 2
    jb verify_payload_error
    cmp ax, A_MAX_CLUSTER
    ja verify_payload_error
    mov word ptr [source_cluster], ax
    jmp verify_payload_sector

verify_payload_last_cluster:
    mov ax, word ptr [source_cluster]
    call fat12_next_cluster
    cmp ax, 0x0FF8
    jb verify_payload_error
    mov ax, word ptr [checksum_low]
    cmp ax, word ptr [manifest_sum_low]
    jne verify_payload_error
    mov ax, word ptr [checksum_high]
    cmp ax, word ptr [manifest_sum_high]
    jne verify_payload_error
    clc
    ret
verify_payload_error:
    stc
    ret

# AX = A: data cluster; returns its first sector LBA in AX.
source_cluster_lba:
    sub ax, 2
    add ax, A_DATA_LBA
    ret

# AX = FAT12 cluster; return its next cluster in AX.
fat12_next_cluster:
    push bx
    push dx
    mov dx, ax
    mov bx, ax
    shr bx, 1
    add bx, ax
    mov ax, word ptr [fat_buffer + bx]
    test dl, 1
    jnz fat12_next_odd
    and ax, 0x0FFF
    jmp fat12_next_done
fat12_next_odd:
    shr ax, 4
fat12_next_done:
    pop dx
    pop bx
    ret

# Install a verified chunk, checking every target sector by read-back.
install_current_chunk:
    mov byte ptr [install_started], 1
    mov dx, OFFSET FLAT:message_writing
    call puts
    mov al, byte ptr [disk_number]
    add al, '0'
    call put_char
    mov dx, OFFSET FLAT:message_writing_suffix
    call puts

    mov ax, word ptr [media_sector_count]
    cmp byte ptr [setup_mode], 0
    jne install_set_count
    cmp ax, C_RESERVED_SECTORS
    jb install_current_error
    mov ax, C_RESERVED_SECTORS
install_set_count:
    mov word ptr [sectors_remaining], ax
    mov ax, word ptr [cimg_first_cluster]
    mov word ptr [source_cluster], ax
    mov ax, word ptr [expected_start_sector]
    mov word ptr [target_lba], ax
    mov word ptr [progress_count], 0

install_sector_loop:
    mov ax, word ptr [source_cluster]
    call source_cluster_lba
    call read_a_sector
    jc install_current_error

    cmp byte ptr [setup_mode], 0
    jne install_write_sector
    cmp word ptr [target_lba], 0
    jne install_write_sector

    # Preserve the target BPB in sector zero while replacing boot code.
    mov ax, word ptr [target_lba]
    mov byte ptr [io_drive], 0x80
    mov byte ptr [io_operation], 0
    mov word ptr [io_buffer_offset], OFFSET FLAT:verify_buffer
    mov word ptr [io_lba], ax
    call disk_transfer
    jc install_current_error
    push es
    mov ax, cs
    mov es, ax
    mov si, OFFSET FLAT:io_buffer
    mov di, OFFSET FLAT:verify_buffer
    mov cx, 3
    rep movsb
    mov si, OFFSET FLAT:io_buffer + 62
    mov di, OFFSET FLAT:verify_buffer + 62
    mov cx, 225
    rep movsw
    pop es
    call target_write_from_verify
    jc install_current_error
    jmp install_sector_written

install_write_sector:
    call target_write_from_io
    jc install_current_error

install_sector_written:
    inc word ptr [target_lba]
    inc word ptr [progress_count]
    cmp word ptr [progress_count], 64
    jb install_no_progress_dot
    mov word ptr [progress_count], 0
    mov al, '.'
    call put_char
install_no_progress_dot:
    dec word ptr [sectors_remaining]
    jz install_current_done
    mov ax, word ptr [source_cluster]
    call fat12_next_cluster
    cmp ax, 2
    jb install_current_error
    cmp ax, A_MAX_CLUSTER
    ja install_current_error
    mov word ptr [source_cluster], ax
    jmp install_sector_loop

install_current_done:
    mov dx, OFFSET FLAT:message_newline
    call puts
    clc
    ret
install_current_error:
    stc
    ret

# Write C:[target_lba] from io_buffer and compare a read-back in verify_buffer.
target_write_from_io:
    mov ax, word ptr [target_lba]
    mov word ptr [io_lba], ax
    mov byte ptr [io_drive], 0x80
    mov byte ptr [io_operation], 1
    mov word ptr [io_buffer_offset], OFFSET FLAT:io_buffer
    call disk_transfer
    jc target_write_io_error

    mov byte ptr [io_operation], 0
    mov word ptr [io_buffer_offset], OFFSET FLAT:verify_buffer
    call disk_transfer
    jc target_write_io_error
    mov si, OFFSET FLAT:io_buffer
    mov di, OFFSET FLAT:verify_buffer
    mov cx, 256
    repe cmpsw
    jne target_write_io_error
    clc
    ret
target_write_io_error:
    stc
    ret

# Write C:[target_lba] from verify_buffer and compare a read-back in io_buffer.
target_write_from_verify:
    mov ax, word ptr [target_lba]
    mov word ptr [io_lba], ax
    mov byte ptr [io_drive], 0x80
    mov byte ptr [io_operation], 1
    mov word ptr [io_buffer_offset], OFFSET FLAT:verify_buffer
    call disk_transfer
    jc target_write_verify_error

    mov byte ptr [io_operation], 0
    mov word ptr [io_buffer_offset], OFFSET FLAT:io_buffer
    call disk_transfer
    jc target_write_verify_error
    mov si, OFFSET FLAT:verify_buffer
    mov di, OFFSET FLAT:io_buffer
    mov cx, 256
    repe cmpsw
    jne target_write_verify_error
    clc
    ret
target_write_verify_error:
    stc
    ret

# AX = LBA on the A: floppy; read one sector into io_buffer.
read_a_sector:
    mov word ptr [io_lba], ax
    mov byte ptr [io_drive], 0
    mov byte ptr [io_operation], 0
    mov word ptr [io_buffer_offset], OFFSET FLAT:io_buffer
    jmp disk_transfer

# Perform one BIOS sector transfer using CHS for A: and EDD for C:.
disk_transfer:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    push bp
    push ds
    push es

    mov byte ptr [io_retries], 3
disk_transfer_retry:
    mov ax, cs
    mov ds, ax
    mov es, ax
    cmp byte ptr [io_drive], 0x80
    jae disk_transfer_edd

    mov ax, word ptr [io_lba]
    xor dx, dx
    mov bx, 36
    div bx
    mov ch, al
    mov ax, dx
    xor dx, dx
    mov bx, 18
    div bx
    mov dh, al
    mov cl, dl
    inc cl
    mov dl, byte ptr [io_drive]
    mov bx, word ptr [io_buffer_offset]
    mov ah, 0x02
    cmp byte ptr [io_operation], 0
    je disk_transfer_chs_ready
    mov ah, 0x03

disk_transfer_chs_ready:
    mov al, 1
    int 0x13
    jnc disk_transfer_ok
    jmp disk_transfer_failed

disk_transfer_edd:
    mov byte ptr [disk_packet], 0x10
    mov byte ptr [disk_packet + 1], 0
    mov word ptr [disk_packet + 2], 1
    mov ax, word ptr [io_buffer_offset]
    mov word ptr [disk_packet + 4], ax
    mov ax, cs
    mov word ptr [disk_packet + 6], ax
    mov ax, word ptr [io_lba]
    mov word ptr [disk_packet + 8], ax
    mov word ptr [disk_packet + 10], 0
    mov dword ptr [disk_packet + 12], 0
    mov si, OFFSET FLAT:disk_packet
    mov dl, byte ptr [io_drive]
    mov ah, 0x42
    cmp byte ptr [io_operation], 0
    je disk_transfer_edd_ready
    mov ah, 0x43

disk_transfer_edd_ready:
    xor al, al
    int 0x13
    jnc disk_transfer_ok

disk_transfer_failed:
    xor ax, ax
    mov dl, byte ptr [io_drive]
    int 0x13
    dec byte ptr [io_retries]
    jnz disk_transfer_retry
    stc
    jmp disk_transfer_done

disk_transfer_ok:
    clc
disk_transfer_done:
    pop es
    pop ds
    pop bp
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

.section .rodata
message_title:
    .ascii "MYSCREEN Setup - install the OS on C: (4 MiB).\r\n$"
message_preserve_option:
    .ascii "1. Update boot/kernel and DESKTOP.COM; keep other files.\r\n$"
message_format_option:
    .ascii "2. Format C: and install cleanly (erases all data).\r\n$"
message_choice_prompt:
    .ascii "Choose 1, 2, or Q to cancel: $"
message_invalid_choice:
    .ascii "Enter 1, 2, or Q.\r\n$"
message_erase_warning:
    .ascii "WARNING: Formatting C: permanently erases all files.\r\nType ERASE to confirm; anything else cancels: $"
message_target_ready:
    .ascii "C: BIOS/capacity checks passed.\r\n$"
message_insert_disk:
    .ascii "Insert installer disk $"
message_of_disk:
    .ascii " of $"
message_insert_suffix:
    .ascii " in A: and press ENTER (Q cancels).$"
message_bad_manifest:
    .ascii "Wrong or out-of-order disk; FAT/manifest validation failed.\r\n$"
message_bad_checksum:
    .ascii "Disk payload checksum mismatch; no sectors from this disk were written.\r\n$"
message_writing:
    .ascii "Writing and verifying C: from disk $"
message_writing_suffix:
    .ascii " (progress dots):\r\n$"
message_preserve_complete:
    .ascii "Updated C: boot, kernel and DESKTOP.COM; other files preserved.\r\n$"
command_update_desktop:
    .asciz "COPY A:\\DESKTOP.COM C:\\DESKTOP.COM"
message_format_complete:
    .ascii "Format/install complete; C: was verified. Remove disks and reboot.\r\n$"
message_preserve_target_invalid:
    .ascii "C: is not a readable, prepared 4 MiB FAT12 volume.\r\n$"
message_format_target_invalid:
    .ascii "C: is too small or BIOS EDD access is unavailable. No data was written.\r\n$"
message_install_error:
    .ascii "C: write/read-back failed. Retry the current disk or cancel.\r\n$"
message_cancelled:
    .ascii "Setup cancelled.\r\n$"
message_cancelled_format_note:
    .ascii "C: may be partially written; rerun SETUP before rebooting.\r\n$"
message_newline:
    .ascii "\r\n$"
name_cimg:
    .ascii "CIMG    BIN"
name_manifest:
    .ascii "SETUP   MAN"

.section .data
setup_mode: .byte 0
install_started: .byte 0
input_length: .byte 0
input_buffer: .space 16, 0
disk_number: .byte 1
expected_disk_count: .byte 0
cimg_found: .byte 0
manifest_found: .byte 0
io_drive: .byte 0
io_operation: .byte 0
io_retries: .byte 0
fat_copy_lba: .word 0
io_lba: .word 0
io_buffer_offset: .word 0
media_sector_count: .word 0
manifest_end_sector: .word 0
expected_start_sector: .word 0
manifest_cluster: .word 0
manifest_file_size: .word 0
cimg_first_cluster: .word 0
cimg_file_size_low: .word 0
cimg_file_size_high: .word 0
manifest_sum_low: .word 0
manifest_sum_high: .word 0
checksum_low: .word 0
checksum_high: .word 0
sectors_remaining: .word 0
source_cluster: .word 0
target_lba: .word 0
progress_count: .word 0
.balign 4
disk_packet: .byte 0x10, 0
              .word 1, 0, 0, 0, 0, 0, 0
io_buffer: .space SECTOR_SIZE, 0
verify_buffer: .space SECTOR_SIZE, 0
fat_buffer: .space A_FAT_SECTORS * SECTOR_SIZE, 0
