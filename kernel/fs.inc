# FAT12 support for the 1.44 MB A: floppy. The first 65 sectors are reserved
# for the BIOS boot sector and the fixed-size MYSCREEN kernel.
.equ FAT12_FAT1_LBA,       65
.equ FAT12_FAT2_LBA,       74
.equ FAT12_FAT_SECTORS,     9
.equ FAT12_ROOT_LBA,        83
.equ FAT12_ROOT_SECTORS,    14
.equ FAT12_ROOT_ENTRIES,    224
.equ FAT12_DATA_LBA,        97
.equ FAT12_CLUSTER_COUNT,   2783
.equ FAT12_MAX_CLUSTER,     2784
.equ FAT12_EOC_MIN,         0x0FF8
.equ FAT12_EOC,             0x0FFF

# Load FAT1 and the complete root directory into RAM. All routines use BIOS
# CHS reads/writes and one-sector transfers through io_buffer.
fs_init:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    mov byte ptr [fs_ready], 0

    mov word ptr [fs_lba], FAT12_FAT1_LBA
    mov word ptr [fs_sector_count], FAT12_FAT_SECTORS
    mov di, OFFSET FLAT:fat_buffer
    call fs_read_region
    jc fs_init_done

    mov word ptr [fs_lba], FAT12_ROOT_LBA
    mov word ptr [fs_sector_count], FAT12_ROOT_SECTORS
    mov di, OFFSET FLAT:root_buffer
    call fs_read_region
    jc fs_init_done

    cmp byte ptr [fat_buffer], 0xF0
    jne fs_init_done
    cmp byte ptr [fat_buffer + 1], 0xFF
    jne fs_init_done
    cmp byte ptr [fat_buffer + 2], 0xFF
    jne fs_init_done
    mov byte ptr [fs_ready], 1

fs_init_done:
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

# Read fs_sector_count sectors from fs_lba into ES:DI.
fs_read_region:
    push ax
    push cx
    push si
    push di
    xor ax, ax
    mov es, ax
    cld
fs_read_region_loop:
    mov ax, word ptr [fs_lba]
    call disk_read_lba
    jc fs_read_region_error
    mov si, OFFSET FLAT:io_buffer
    mov cx, 512
    rep movsb
    inc word ptr [fs_lba]
    dec word ptr [fs_sector_count]
    jnz fs_read_region_loop
    clc
    jmp fs_read_region_done
fs_read_region_error:
    stc
fs_read_region_done:
    pop di
    pop si
    pop cx
    pop ax
    ret

# AX = logical sector number. CF reports BIOS read/write failure.
disk_read_lba:
    mov byte ptr [io_function], 0x02
    jmp disk_transfer_lba

disk_write_lba:
    mov byte ptr [io_function], 0x03

disk_transfer_lba:
    mov word ptr [io_lba], ax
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
    xor ax, ax
    mov ds, ax
    mov es, ax

    # 18 sectors/track, two heads: cylinder = LBA/36.
    mov ax, word ptr [io_lba]
    xor dx, dx
    mov bx, 36
    div bx
    mov ch, al

    # The remainder selects head (0/1) and one-based sector (1..18).
    mov ax, dx
    xor dx, dx
    mov bx, 18
    div bx
    mov dh, al
    mov cl, dl
    inc cl

    mov dl, byte ptr [disk_drive]
    mov bx, OFFSET FLAT:io_buffer
    mov ah, byte ptr [io_function]
    mov al, 1
    int 0x13
    jnc disk_transfer_ok

    xor ax, ax
    mov dl, byte ptr [disk_drive]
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

# Copy fs_sector_count sectors from DS:SI to the floppy starting at fs_lba.
fs_write_region:
    push ax
    push bx
    push cx
    push dx
    push di
    xor ax, ax
    mov es, ax
    cld
fs_write_region_loop:
    mov di, OFFSET FLAT:io_buffer
    mov cx, 512
    rep movsb
    mov ax, word ptr [fs_lba]
    call disk_write_lba
    jc fs_write_region_error
    inc word ptr [fs_lba]
    dec word ptr [fs_sector_count]
    jnz fs_write_region_loop
    clc
    jmp fs_write_region_done
fs_write_region_error:
    stc
fs_write_region_done:
    pop di
    pop dx
    pop cx
    pop bx
    pop ax
    ret

fs_sync_fat:
    mov word ptr [fs_lba], FAT12_FAT1_LBA
    mov word ptr [fs_sector_count], FAT12_FAT_SECTORS
    mov si, OFFSET FLAT:fat_buffer
    call fs_write_region
    jc fs_sync_fat_done

    mov word ptr [fs_lba], FAT12_FAT2_LBA
    mov word ptr [fs_sector_count], FAT12_FAT_SECTORS
    mov si, OFFSET FLAT:fat_buffer
    call fs_write_region
fs_sync_fat_done:
    ret

fs_sync_root:
    mov word ptr [fs_lba], FAT12_ROOT_LBA
    mov word ptr [fs_sector_count], FAT12_ROOT_SECTORS
    mov si, OFFSET FLAT:root_buffer
    call fs_write_region
    ret

# FAT12 entry helpers: AX=cluster; fat_get returns AX, fat_set uses DX=value.
fat_get:
    push bx
    push dx
    mov dx, ax
    mov bx, ax
    shr bx, 1
    add bx, ax
    mov ax, word ptr [fat_buffer + bx]
    test dx, 1
    jnz fat_get_odd
    and ax, 0x0FFF
    jmp fat_get_done
fat_get_odd:
    shr ax, 4
fat_get_done:
    pop dx
    pop bx
    ret

fat_set:
    push ax
    push bx
    push cx
    push dx
    mov cx, ax
    mov bx, ax
    shr bx, 1
    add bx, ax
    mov ax, word ptr [fat_buffer + bx]
    test cx, 1
    jnz fat_set_odd
    and ax, 0xF000
    and dx, 0x0FFF
    or ax, dx
    jmp fat_set_store
fat_set_odd:
    and ax, 0x000F
    and dx, 0x0FFF
    shl dx, 4
    or ax, dx
fat_set_store:
    mov word ptr [fat_buffer + bx], ax
    pop dx
    pop cx
    pop bx
    pop ax
    ret

allocate_cluster:
    mov word ptr [scan_cluster], 2
    mov word ptr [clusters_to_scan], FAT12_CLUSTER_COUNT
allocate_cluster_loop:
    mov ax, word ptr [scan_cluster]
    call fat_get
    test ax, ax
    jz allocate_cluster_found
    inc word ptr [scan_cluster]
    dec word ptr [clusters_to_scan]
    jnz allocate_cluster_loop
    stc
    ret
allocate_cluster_found:
    mov ax, word ptr [scan_cluster]
    mov word ptr [file_cluster], ax
    mov dx, FAT12_EOC
    call fat_set
    mov ax, word ptr [file_cluster]
    clc
    ret

# AX = first cluster. Free a complete chain, with bounds for damaged FATs.
free_chain:
    push ax
    push bx
    push dx
    mov word ptr [chain_cluster], ax
    mov word ptr [chain_steps], FAT12_CLUSTER_COUNT
free_chain_loop:
    mov ax, word ptr [chain_cluster]
    cmp ax, 2
    jb free_chain_done
    cmp ax, FAT12_MAX_CLUSTER
    ja free_chain_done
    call fat_get
    mov word ptr [chain_next], ax
    mov ax, word ptr [chain_cluster]
    xor dx, dx
    call fat_set
    mov ax, word ptr [chain_next]
    cmp ax, FAT12_EOC_MIN
    jae free_chain_done
    cmp ax, 2
    jb free_chain_done
    mov word ptr [chain_cluster], ax
    dec word ptr [chain_steps]
    jnz free_chain_loop
free_chain_done:
    pop dx
    pop bx
    pop ax
    ret

# Skip ASCII spaces at DS:SI.
skip_spaces:
    cmp byte ptr [si], ' '
    jne skip_spaces_done
    inc si
    jmp skip_spaces
skip_spaces_done:
    ret

# Parse the filename following the command. file_command_length is set by
# the handler; SI returns pointing at the optional text payload for WRITE.
parse_command_filename:
    mov si, OFFSET FLAT:input_raw_buf
    call skip_spaces
    xor bx, bx
    mov bl, byte ptr [file_command_length]
    add si, bx
    call skip_spaces
    call parse_filename
    ret

# Parse a DOS 8.3 filename from DS:SI into filename_buf, uppercasing letters.
parse_filename:
    push ax
    push bx
    push cx
    push di
    mov byte ptr [filename_valid], 1
    mov byte ptr [filename_base_len], 0
    mov byte ptr [filename_ext_len], 0
    mov byte ptr [filename_dot_seen], 0
    mov di, OFFSET FLAT:filename_buf
    mov cx, 11
    mov al, ' '
parse_filename_fill:
    mov byte ptr [di], al
    inc di
    loop parse_filename_fill
    mov di, OFFSET FLAT:filename_buf

parse_filename_char:
    lodsb
    test al, al
    jz parse_filename_end_nul
    cmp al, ' '
    je parse_filename_end
    cmp al, '.'
    jne parse_filename_normal
    cmp byte ptr [filename_dot_seen], 0
    jne parse_filename_bad
    cmp byte ptr [filename_base_len], 0
    je parse_filename_bad
    mov byte ptr [filename_dot_seen], 1
    mov di, OFFSET FLAT:filename_buf + 8
    jmp parse_filename_char

parse_filename_normal:
    cmp al, 'a'
    jb parse_filename_check_upper
    cmp al, 'z'
    ja parse_filename_check_upper
    sub al, 32
parse_filename_check_upper:
    cmp al, 'A'
    jb parse_filename_check_digit
    cmp al, 'Z'
    jbe parse_filename_valid_char
parse_filename_check_digit:
    cmp al, '0'
    jb parse_filename_check_special
    cmp al, '9'
    jbe parse_filename_valid_char
parse_filename_check_special:
    cmp al, '_'
    je parse_filename_valid_char
    cmp al, '-'
    jne parse_filename_bad

parse_filename_valid_char:
    cmp byte ptr [filename_dot_seen], 0
    jne parse_filename_extension
    cmp byte ptr [filename_base_len], 8
    jae parse_filename_bad
    mov byte ptr [di], al
    inc di
    inc byte ptr [filename_base_len]
    jmp parse_filename_char
parse_filename_extension:
    cmp byte ptr [filename_ext_len], 3
    jae parse_filename_bad
    mov byte ptr [di], al
    inc di
    inc byte ptr [filename_ext_len]
    jmp parse_filename_char

parse_filename_end_nul:
    dec si
parse_filename_end:
    cmp byte ptr [filename_base_len], 0
    je parse_filename_bad
    call skip_spaces
    jmp parse_filename_done
parse_filename_bad:
    mov byte ptr [filename_valid], 0
parse_filename_done:
    pop di
    pop cx
    pop bx
    pop ax
    ret

# Search root_buffer. Returns file_found, file_entry_ptr, and free slot pointer.
find_file:
    mov byte ptr [file_found], 0
    mov word ptr [file_entry_ptr], 0
    mov word ptr [free_entry_ptr], 0
    mov di, OFFSET FLAT:root_buffer
    mov cx, FAT12_ROOT_ENTRIES
find_file_loop:
    cmp byte ptr [di], 0
    je find_file_end_marker
    cmp byte ptr [di], 0xE5
    je find_file_deleted
    mov al, byte ptr [di + 11]
    test al, 0x18
    jnz find_file_next
    push cx
    push di
    mov si, OFFSET FLAT:filename_buf
    mov cx, 11
    repe cmpsb
    pop di
    pop cx
    je find_file_found
find_file_next:
    add di, 32
    loop find_file_loop
    jmp find_file_done
find_file_deleted:
    cmp word ptr [free_entry_ptr], 0
    jne find_file_next
    mov word ptr [free_entry_ptr], di
    jmp find_file_next
find_file_end_marker:
    cmp word ptr [free_entry_ptr], 0
    jne find_file_done
    mov word ptr [free_entry_ptr], di
    jmp find_file_done
find_file_found:
    mov word ptr [file_entry_ptr], di
    mov byte ptr [file_found], 1
    ret
find_file_done:
    mov ax, word ptr [free_entry_ptr]
    mov word ptr [file_entry_ptr], ax
    ret

handle_file_usage:
    mov si, OFFSET FLAT:file_usage
    call puts
    ret

handle_fs_unavailable:
    mov si, OFFSET FLAT:fs_unavailable_message
    call puts
    ret

handle_bad_filename:
    mov si, OFFSET FLAT:bad_filename_message
    call puts
    ret

handle_file_not_found:
    mov si, OFFSET FLAT:file_not_found_message
    call puts
    ret

handle_disk_error:
    mov si, OFFSET FLAT:file_disk_error_message
    call puts
    ret

handle_directory_full:
    mov si, OFFSET FLAT:directory_full_message
    call puts
    ret

handle_disk_full:
    mov si, OFFSET FLAT:disk_full_message
    call puts
    ret

handle_file_too_long:
    mov si, OFFSET FLAT:file_too_long_message
    call puts
    ret

handle_file_corrupt:
    mov si, OFFSET FLAT:file_corrupt_message
    call puts
    ret

handle_dir:
    cmp byte ptr [fs_ready], 1
    jne handle_fs_unavailable
    mov si, OFFSET FLAT:dir_heading
    call puts
    mov byte ptr [directory_count], 0
    mov di, OFFSET FLAT:root_buffer
    mov cx, FAT12_ROOT_ENTRIES
handle_dir_loop:
    cmp byte ptr [di], 0
    je handle_dir_done
    cmp byte ptr [di], 0xE5
    je handle_dir_next
    mov al, byte ptr [di + 11]
    test al, 0x18
    jnz handle_dir_next
    mov word ptr [dir_entry_ptr], di
    inc byte ptr [directory_count]
    mov si, di
    call print_fat_name
    call print_newline
handle_dir_next:
    add di, 32
    loop handle_dir_loop
handle_dir_done:
    cmp byte ptr [directory_count], 0
    jne handle_dir_return
    mov si, OFFSET FLAT:dir_empty
    call puts
handle_dir_return:
    ret

handle_type:
    mov byte ptr [file_command_length], 4
    jmp handle_type_common
handle_cat:
    mov byte ptr [file_command_length], 3
handle_type_common:
    cmp byte ptr [fs_ready], 1
    jne handle_fs_unavailable
    call parse_command_filename
    cmp byte ptr [filename_valid], 1
    jne handle_bad_filename
    call find_file
    cmp byte ptr [file_found], 1
    jne handle_file_not_found

    mov di, word ptr [file_entry_ptr]
    mov ax, word ptr [di + 26]
    mov word ptr [file_cluster], ax
    mov ax, word ptr [di + 28]
    mov word ptr [file_remaining_low], ax
    mov ax, word ptr [di + 30]
    mov word ptr [file_remaining_high], ax
    mov word ptr [file_chain_steps], FAT12_CLUSTER_COUNT
    mov ax, word ptr [file_remaining_low]
    or ax, word ptr [file_remaining_high]
    jz handle_type_empty

handle_type_read_cluster:
    cmp word ptr [file_chain_steps], 0
    je handle_file_corrupt
    mov ax, word ptr [file_cluster]
    cmp ax, 2
    jb handle_file_corrupt
    cmp ax, FAT12_MAX_CLUSTER
    ja handle_file_corrupt

    cmp word ptr [file_remaining_high], 0
    jne handle_type_full_sector
    cmp word ptr [file_remaining_low], 512
    jae handle_type_full_sector
    mov ax, word ptr [file_remaining_low]
    mov word ptr [file_sector_bytes], ax
    jmp handle_type_read_sector
handle_type_full_sector:
    mov word ptr [file_sector_bytes], 512
handle_type_read_sector:
    mov ax, word ptr [file_cluster]
    sub ax, 2
    add ax, FAT12_DATA_LBA
    call disk_read_lba
    jc handle_disk_error

    mov si, OFFSET FLAT:io_buffer
    mov cx, word ptr [file_sector_bytes]
handle_type_print_loop:
    lodsb
    cmp al, 0x0D
    je handle_type_print_char
    cmp al, 0x0A
    je handle_type_print_char
    cmp al, 0x09
    je handle_type_print_char
    cmp al, 0x20
    jae handle_type_print_char
    mov al, '.'
handle_type_print_char:
    call putc
    loop handle_type_print_loop

    mov ax, word ptr [file_remaining_low]
    sub ax, word ptr [file_sector_bytes]
    mov word ptr [file_remaining_low], ax
    mov ax, word ptr [file_remaining_high]
    sbb ax, 0
    mov word ptr [file_remaining_high], ax
    mov ax, word ptr [file_remaining_low]
    or ax, word ptr [file_remaining_high]
    jz handle_type_done

    mov ax, word ptr [file_cluster]
    call fat_get
    cmp ax, FAT12_EOC_MIN
    jae handle_file_corrupt
    cmp ax, 2
    jb handle_file_corrupt
    cmp ax, FAT12_MAX_CLUSTER
    ja handle_file_corrupt
    mov word ptr [file_cluster], ax
    dec word ptr [file_chain_steps]
    jmp handle_type_read_cluster
handle_type_empty:
    call print_newline
    ret
handle_type_done:
    call print_newline
    ret

handle_write:
    mov byte ptr [file_command_length], 5
    cmp byte ptr [fs_ready], 1
    jne handle_fs_unavailable
    call parse_command_filename
    cmp byte ptr [filename_valid], 1
    jne handle_bad_filename
    mov word ptr [file_content_ptr], si

    # The shell line is bounded to 127 characters, so a text file fits in one
    # FAT cluster. Clear padding before copying the exact case-preserved text.
    mov di, OFFSET FLAT:io_buffer
    mov cx, 512
    xor ax, ax
    cld
    rep stosb
    mov si, word ptr [file_content_ptr]
    mov word ptr [file_size], 0
    mov di, OFFSET FLAT:io_buffer
handle_write_copy:
    lodsb
    test al, al
    jz handle_write_copy_done
    cmp word ptr [file_size], 512
    jae handle_file_too_long
    mov byte ptr [di], al
    inc di
    inc word ptr [file_size]
    jmp handle_write_copy
handle_write_copy_done:
    call find_file
    cmp byte ptr [file_found], 1
    je handle_write_existing
    cmp word ptr [file_entry_ptr], 0
    je handle_directory_full
    mov word ptr [old_file_cluster], 0
    jmp handle_write_allocate
handle_write_existing:
    mov di, word ptr [file_entry_ptr]
    mov ax, word ptr [di + 26]
    mov word ptr [old_file_cluster], ax

handle_write_allocate:
    mov word ptr [file_cluster], 0
    cmp word ptr [file_size], 0
    je handle_write_update_entry
    call allocate_cluster
    jc handle_disk_full
    mov word ptr [file_cluster], ax
    sub ax, 2
    add ax, FAT12_DATA_LBA
    call disk_write_lba
    jc handle_write_rollback

handle_write_update_entry:
    mov ax, word ptr [old_file_cluster]
    call free_chain

    mov di, word ptr [file_entry_ptr]
    mov cx, 32
    xor ax, ax
    cld
    rep stosb
    mov di, word ptr [file_entry_ptr]
    mov si, OFFSET FLAT:filename_buf
    mov cx, 11
    rep movsb
    mov di, word ptr [file_entry_ptr]
    mov byte ptr [di + 11], 0x20
    mov word ptr [di + 14], 0
    mov word ptr [di + 16], 0x0021
    mov word ptr [di + 18], 0x0021
    mov word ptr [di + 22], 0
    mov word ptr [di + 24], 0x0021
    mov ax, word ptr [file_cluster]
    mov word ptr [di + 26], ax
    mov ax, word ptr [file_size]
    mov word ptr [di + 28], ax
    mov word ptr [di + 30], 0

    call fs_sync_fat
    jc handle_disk_error
    call fs_sync_root
    jc handle_disk_error
    mov si, OFFSET FLAT:file_saved_prefix
    call puts
    mov si, OFFSET FLAT:filename_buf
    call print_fat_name
    call print_newline
    ret

handle_write_rollback:
    mov ax, word ptr [file_cluster]
    call free_chain
    jmp handle_disk_error

handle_delete:
    mov byte ptr [file_command_length], 3
    cmp byte ptr [fs_ready], 1
    jne handle_fs_unavailable
    call parse_command_filename
    cmp byte ptr [filename_valid], 1
    jne handle_bad_filename
    call find_file
    cmp byte ptr [file_found], 1
    jne handle_file_not_found
    mov di, word ptr [file_entry_ptr]
    mov ax, word ptr [di + 26]
    call free_chain
    mov di, word ptr [file_entry_ptr]
    mov byte ptr [di], 0xE5
    call fs_sync_fat
    jc handle_disk_error
    call fs_sync_root
    jc handle_disk_error
    mov si, OFFSET FLAT:file_deleted_prefix
    call puts
    mov si, OFFSET FLAT:filename_buf
    call print_fat_name
    call print_newline
    ret

# Convert the 11-byte FAT short name at SI into display_name and print it.
print_fat_name:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    mov word ptr [name_source], si
    mov si, word ptr [name_source]
    mov di, OFFSET FLAT:display_name
    mov cx, 8
print_fat_name_base:
    mov al, byte ptr [si]
    cmp al, ' '
    je print_fat_name_base_done
    mov byte ptr [di], al
    inc si
    inc di
    loop print_fat_name_base
print_fat_name_base_done:
    mov si, word ptr [name_source]
    add si, 8
    cmp byte ptr [si], ' '
    je print_fat_name_terminate
    mov byte ptr [di], '.'
    inc di
    mov cx, 3
print_fat_name_ext:
    mov al, byte ptr [si]
    cmp al, ' '
    je print_fat_name_terminate
    mov byte ptr [di], al
    inc si
    inc di
    loop print_fat_name_ext
print_fat_name_terminate:
    mov byte ptr [di], 0
    mov si, OFFSET FLAT:display_name
    call puts
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret
