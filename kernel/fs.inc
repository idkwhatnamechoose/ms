# A: is a standard 1.44 MB FAT12 floppy. C: is a small 4 MiB FAT12 hard
# disk volume; two sectors per cluster keep its cluster count FAT12-compatible.
.equ FAT12_FAT1_LBA_A,       65
.equ FAT12_FAT2_LBA_A,       74
.equ FAT12_FAT_SECTORS_A,     9
.equ FAT12_ROOT_LBA_A,        83
.equ FAT12_ROOT_SECTORS,      14
.equ FAT12_ROOT_ENTRIES,     224
.equ FAT12_DATA_LBA_A,        97
.equ FAT12_CLUSTER_COUNT_A, 2783
.equ FAT12_MAX_CLUSTER_A,   2784
.equ FAT12_FAT1_LBA_C,       65
.equ FAT12_FAT2_LBA_C,       77
.equ FAT12_FAT_SECTORS_C,    12
.equ FAT12_ROOT_LBA_C,       89
.equ FAT12_DATA_LBA_C,      103
.equ FAT12_CLUSTER_COUNT_C,4044
.equ FAT12_MAX_CLUSTER_C,  4045
.equ FAT12_SECTORS_PER_CLUSTER_A, 1
.equ FAT12_SECTORS_PER_CLUSTER_C, 2
.equ FAT12_MEDIA_A,        0xF0
.equ FAT12_MEDIA_C,        0xF8
.equ FAT12_EOC_MIN,         0x0FF8
.equ FAT12_EOC,             0x0FFF
.equ MAX_PATH_DEPTH,        32
.equ COM_LOAD_SEGMENT,      0x1000
.equ COM_LOAD_OFFSET,       0x0100
.equ COM_MAX_SIZE,          0xF000
.equ API_LIST_CAPACITY,     18
.equ MAX_PROGRAM_NESTING,    4

# Load FAT1 and the complete root directory into RAM for the selected volume.
fs_init:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    push ds
    push es
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov byte ptr [fs_ready], 0

    # Reset the selected BIOS device before each command. A: uses CHS; C: EDD.
    xor ax, ax
    mov dl, byte ptr [disk_drive]
    int 0x13
    jc fs_init_done

    cmp byte ptr [disk_drive], 0x80
    jb fs_init_floppy_layout
    mov word ptr [fs_fat1_lba], FAT12_FAT1_LBA_C
    mov word ptr [fs_fat2_lba], FAT12_FAT2_LBA_C
    mov word ptr [fs_fat_sectors], FAT12_FAT_SECTORS_C
    mov word ptr [fs_root_lba], FAT12_ROOT_LBA_C
    mov word ptr [fs_data_lba], FAT12_DATA_LBA_C
    mov word ptr [fs_cluster_count], FAT12_CLUSTER_COUNT_C
    mov word ptr [fs_max_cluster], FAT12_MAX_CLUSTER_C
    mov word ptr [fs_sectors_per_cluster], FAT12_SECTORS_PER_CLUSTER_C
    mov word ptr [fs_entries_per_cluster], FAT12_SECTORS_PER_CLUSTER_C * 16
    mov byte ptr [fs_media_descriptor], FAT12_MEDIA_C
    jmp fs_init_read_volume
fs_init_floppy_layout:
    mov word ptr [fs_fat1_lba], FAT12_FAT1_LBA_A
    mov word ptr [fs_fat2_lba], FAT12_FAT2_LBA_A
    mov word ptr [fs_fat_sectors], FAT12_FAT_SECTORS_A
    mov word ptr [fs_root_lba], FAT12_ROOT_LBA_A
    mov word ptr [fs_data_lba], FAT12_DATA_LBA_A
    mov word ptr [fs_cluster_count], FAT12_CLUSTER_COUNT_A
    mov word ptr [fs_max_cluster], FAT12_MAX_CLUSTER_A
    mov word ptr [fs_sectors_per_cluster], FAT12_SECTORS_PER_CLUSTER_A
    mov word ptr [fs_entries_per_cluster], FAT12_SECTORS_PER_CLUSTER_A * 16
    mov byte ptr [fs_media_descriptor], FAT12_MEDIA_A

fs_init_read_volume:
    mov ax, word ptr [fs_fat1_lba]
    mov word ptr [fs_lba], ax
    mov ax, word ptr [fs_fat_sectors]
    mov word ptr [fs_sector_count], ax
    mov di, OFFSET FLAT:fat_buffer
    call fs_read_region
    jc fs_init_done

    mov ax, word ptr [fs_root_lba]
    mov word ptr [fs_lba], ax
    mov word ptr [fs_sector_count], FAT12_ROOT_SECTORS
    mov di, OFFSET FLAT:root_buffer
    call fs_read_region
    jc fs_init_done

    mov al, byte ptr [fs_media_descriptor]
    cmp byte ptr [fat_buffer], al
    jne fs_init_done
    cmp byte ptr [fat_buffer + 1], 0xFF
    jne fs_init_done
    cmp byte ptr [fat_buffer + 2], 0xFF
    jne fs_init_done
    mov al, byte ptr [disk_drive]
    mov byte ptr [fs_loaded_drive], al
    mov byte ptr [fs_ready], 1

fs_init_done:
    pop es
    pop ds
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

# Reload whichever logical drive is currently selected by the shell.
fs_init_current:
    cmp byte ptr [current_drive], 0
    jne fs_init_current_c
    mov byte ptr [disk_drive], 0
    jmp fs_init_current_load
fs_init_current_c:
    mov byte ptr [disk_drive], 0x80
fs_init_current_load:
    call fs_init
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
    cmp byte ptr [disk_drive], 0x80
    jae disk_transfer_edd

    # A: floppy uses its fixed 18-sector, two-head CHS geometry.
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
    mov dl, byte ptr [disk_drive]
    mov bx, OFFSET FLAT:io_buffer
    mov ah, byte ptr [io_function]
    mov al, 1
    int 0x13
    jnc disk_transfer_ok
    jmp disk_transfer_failed

disk_transfer_edd:
    # C: hard disk uses one-sector INT 13h extensions transfers.
    mov byte ptr [disk_packet], 0x10
    mov byte ptr [disk_packet + 1], 0
    mov word ptr [disk_packet + 2], 1
    mov word ptr [disk_packet + 4], OFFSET FLAT:io_buffer
    mov word ptr [disk_packet + 6], 0
    mov ax, word ptr [io_lba]
    mov word ptr [disk_packet + 8], ax
    mov word ptr [disk_packet + 10], 0
    mov dword ptr [disk_packet + 12], 0
    mov si, OFFSET FLAT:disk_packet
    mov dl, byte ptr [disk_drive]
    mov ah, byte ptr [io_function]
    or ah, 0x40
    xor al, al
    int 0x13
    jnc disk_transfer_ok

disk_transfer_failed:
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

# AX=cluster; return the first sector of that cluster in AX.
cluster_to_lba:
    sub ax, 2
    xor dx, dx
    mov bx, word ptr [fs_sectors_per_cluster]
    mul bx
    add ax, word ptr [fs_data_lba]
    ret

# Copy fs_sector_count sectors from DS:SI to the selected volume at fs_lba.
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
    mov ax, word ptr [fs_fat1_lba]
    mov word ptr [fs_lba], ax
    mov ax, word ptr [fs_fat_sectors]
    mov word ptr [fs_sector_count], ax
    mov si, OFFSET FLAT:fat_buffer
    call fs_write_region
    jc fs_sync_fat_done

    mov ax, word ptr [fs_fat2_lba]
    mov word ptr [fs_lba], ax
    mov ax, word ptr [fs_fat_sectors]
    mov word ptr [fs_sector_count], ax
    mov si, OFFSET FLAT:fat_buffer
    call fs_write_region
fs_sync_fat_done:
    ret

fs_sync_root:
    mov ax, word ptr [fs_root_lba]
    mov word ptr [fs_lba], ax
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
    mov ax, word ptr [fs_cluster_count]
    mov word ptr [clusters_to_scan], ax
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
    mov ax, word ptr [fs_cluster_count]
    mov word ptr [chain_steps], ax
free_chain_loop:
    mov ax, word ptr [chain_cluster]
    cmp ax, 2
    jb free_chain_done
    cmp ax, word ptr [fs_max_cluster]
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
    mov byte ptr [path_separator_seen], 0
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
    cmp al, '/'
    je parse_filename_separator
    cmp al, 0x5C
    je parse_filename_separator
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

parse_filename_separator:
    mov byte ptr [path_separator_seen], 1
    cmp byte ptr [filename_base_len], 0
    je parse_filename_bad
    jmp parse_filename_end
parse_filename_end_nul:
    dec si
parse_filename_end:
    cmp byte ptr [filename_base_len], 0
    je parse_filename_bad
    cmp byte ptr [path_separator_seen], 1
    je parse_filename_done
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

# Search one FAT directory. dir_search_cluster=0 selects root_buffer; a
# nonzero cluster selects a chained 16-entry-per-sector subdirectory.
find_file:
find_entry:
    mov byte ptr [file_found], 0
    mov byte ptr [dir_error], 0
    mov byte ptr [dir_corrupt], 0
    mov byte ptr [free_candidate_set], 0
    mov word ptr [file_entry_ptr], 0
    mov word ptr [free_entry_ptr], 0
    mov word ptr [dir_entry_cluster], 0
    mov word ptr [dir_chain_tail], 0
    cmp word ptr [dir_search_cluster], 0
    jne find_entry_subdirectory

    mov di, OFFSET FLAT:root_buffer
    mov cx, FAT12_ROOT_ENTRIES
find_entry_root_loop:
    cmp byte ptr [di], 0
    je find_entry_root_end
    cmp byte ptr [di], 0xE5
    je find_entry_root_deleted
    mov al, byte ptr [di + 11]
    test al, 0x08
    jnz find_entry_root_next
    push cx
    push di
    push si
    mov si, OFFSET FLAT:filename_buf
    mov cx, 11
    repe cmpsb
    pop si
    pop di
    pop cx
    je find_entry_root_found
find_entry_root_next:
    add di, 32
    loop find_entry_root_loop
    jmp find_entry_root_done
find_entry_root_deleted:
    cmp word ptr [free_entry_ptr], 0
    jne find_entry_root_next
    mov word ptr [free_entry_ptr], di
    jmp find_entry_root_next
find_entry_root_end:
    cmp word ptr [free_entry_ptr], 0
    jne find_entry_root_done
    mov word ptr [free_entry_ptr], di
    jmp find_entry_root_done
find_entry_root_found:
    mov word ptr [file_entry_ptr], di
    mov byte ptr [file_found], 1
    ret
find_entry_root_done:
    mov ax, word ptr [free_entry_ptr]
    mov word ptr [file_entry_ptr], ax
    ret

find_entry_subdirectory:
    mov ax, word ptr [dir_search_cluster]
    cmp ax, 2
    jb find_entry_bad_chain
    cmp ax, word ptr [fs_max_cluster]
    ja find_entry_bad_chain
    mov word ptr [dir_scan_cluster], ax
    mov ax, word ptr [fs_cluster_count]
    mov word ptr [dir_scan_steps], ax
find_entry_sub_cluster:
    mov ax, word ptr [dir_scan_cluster]
    call directory_load_cluster
    jc find_entry_disk_error
    mov di, OFFSET FLAT:dir_buffer
    mov cx, word ptr [fs_entries_per_cluster]
find_entry_sub_loop:
    cmp byte ptr [di], 0
    je find_entry_sub_end_marker
    cmp byte ptr [di], 0xE5
    je find_entry_sub_deleted
    mov al, byte ptr [di + 11]
    test al, 0x08
    jnz find_entry_sub_next
    push cx
    push di
    push si
    mov si, OFFSET FLAT:filename_buf
    mov cx, 11
    repe cmpsb
    pop si
    pop di
    pop cx
    je find_entry_sub_found
find_entry_sub_next:
    add di, 32
    loop find_entry_sub_loop
    jmp find_entry_sub_follow_chain
find_entry_sub_deleted:
    cmp byte ptr [free_candidate_set], 0
    jne find_entry_sub_next
    mov byte ptr [free_candidate_set], 1
    mov ax, word ptr [dir_scan_cluster]
    mov word ptr [free_entry_cluster], ax
    mov ax, di
    sub ax, OFFSET FLAT:dir_buffer
    mov word ptr [free_entry_offset], ax
    jmp find_entry_sub_next
find_entry_sub_end_marker:
    cmp byte ptr [free_candidate_set], 0
    jne find_entry_sub_mark_tail
    mov byte ptr [free_candidate_set], 1
    mov ax, word ptr [dir_scan_cluster]
    mov word ptr [free_entry_cluster], ax
    mov ax, di
    sub ax, OFFSET FLAT:dir_buffer
    mov word ptr [free_entry_offset], ax
find_entry_sub_mark_tail:
    mov ax, word ptr [dir_scan_cluster]
    mov word ptr [dir_chain_tail], ax
    jmp find_entry_sub_finish
find_entry_sub_found:
    mov word ptr [file_entry_ptr], di
    mov ax, word ptr [dir_scan_cluster]
    mov word ptr [dir_entry_cluster], ax
    mov byte ptr [file_found], 1
    ret

find_entry_sub_follow_chain:
    mov ax, word ptr [dir_scan_cluster]
    call fat_get
    cmp ax, FAT12_EOC_MIN
    jae find_entry_sub_chain_end
    cmp ax, 2
    jb find_entry_bad_chain
    cmp ax, word ptr [fs_max_cluster]
    ja find_entry_bad_chain
    mov word ptr [dir_scan_cluster], ax
    dec word ptr [dir_scan_steps]
    jnz find_entry_sub_cluster
find_entry_bad_chain:
    mov byte ptr [dir_corrupt], 1
    ret
find_entry_sub_chain_end:
    mov ax, word ptr [dir_scan_cluster]
    mov word ptr [dir_chain_tail], ax
find_entry_sub_finish:
    cmp byte ptr [free_candidate_set], 1
    jne find_entry_sub_done
    mov ax, word ptr [free_entry_cluster]
    call directory_load_cluster
    jc find_entry_disk_error
    mov di, OFFSET FLAT:dir_buffer
    add di, word ptr [free_entry_offset]
    mov word ptr [free_entry_ptr], di
    mov word ptr [file_entry_ptr], di
    mov ax, word ptr [free_entry_cluster]
    mov word ptr [dir_entry_cluster], ax
find_entry_sub_done:
    ret
find_entry_disk_error:
    mov byte ptr [dir_error], 1
    ret

# Reserve a free entry after find_entry. Full subdirectories grow by one cluster.
# dir_reserve_error: 1=directory full, 2=disk full, 3=corrupt chain.
directory_reserve_entry:
    mov byte ptr [dir_slot_extended], 0
    mov byte ptr [dir_reserve_error], 0
    cmp word ptr [free_entry_ptr], 0
    jne directory_reserve_ok
    cmp word ptr [dir_search_cluster], 0
    je directory_reserve_full
    mov ax, word ptr [dir_chain_tail]
    cmp ax, 2
    jb directory_reserve_corrupt
    mov word ptr [dir_parent_tail], ax
    call allocate_cluster
    jc directory_reserve_disk_full
    mov word ptr [dir_new_cluster], ax
    mov ax, word ptr [dir_parent_tail]
    mov dx, word ptr [dir_new_cluster]
    call fat_set
    mov ax, word ptr [dir_new_cluster]
    mov word ptr [dir_entry_cluster], ax
    mov di, OFFSET FLAT:dir_buffer
    xor ax, ax
    mov cx, word ptr [fs_sectors_per_cluster]
    shl cx, 8
    cld
    rep stosw
    mov word ptr [free_entry_ptr], OFFSET FLAT:dir_buffer
    mov word ptr [file_entry_ptr], OFFSET FLAT:dir_buffer
    mov byte ptr [dir_slot_extended], 1
    clc
    ret
directory_reserve_full:
    mov byte ptr [dir_reserve_error], 1
    stc
    ret
directory_reserve_disk_full:
    mov byte ptr [dir_reserve_error], 2
    stc
    ret
directory_reserve_corrupt:
    mov byte ptr [dir_reserve_error], 3
    stc
    ret
directory_reserve_ok:
    clc
    ret

# Read/write a complete data cluster into/from dir_buffer. AX selects cluster.
directory_load_cluster:
    mov word ptr [dir_io_cluster], ax
    cmp ax, 2
    jb directory_load_bad_cluster
    cmp ax, word ptr [fs_max_cluster]
    ja directory_load_bad_cluster
    call cluster_to_lba
    mov word ptr [dir_io_lba], ax
    mov word ptr [dir_io_sector_index], 0
    push ax
    push cx
    push si
    push di
    push es
    xor ax, ax
    mov es, ax
    mov di, OFFSET FLAT:dir_buffer
directory_load_sector:
    mov ax, word ptr [dir_io_lba]
    add ax, word ptr [dir_io_sector_index]
    call disk_read_lba
    jc directory_load_sector_error
    mov si, OFFSET FLAT:io_buffer
    mov cx, 256
    cld
    rep movsw
    inc word ptr [dir_io_sector_index]
    mov ax, word ptr [dir_io_sector_index]
    cmp ax, word ptr [fs_sectors_per_cluster]
    jb directory_load_sector
    pop es
    pop di
    pop si
    pop cx
    pop ax
    clc
    ret
directory_load_sector_error:
    pop es
    pop di
    pop si
    pop cx
    pop ax
    stc
    ret
directory_load_bad_cluster:
    stc
    ret

directory_write_cluster:
    mov word ptr [dir_io_cluster], ax
    cmp ax, 2
    jb directory_write_bad_cluster
    cmp ax, word ptr [fs_max_cluster]
    ja directory_write_bad_cluster
    call cluster_to_lba
    mov word ptr [dir_io_lba], ax
    mov word ptr [dir_io_sector_index], 0
    push ax
    push cx
    push si
    push di
    push es
    xor ax, ax
    mov es, ax
    mov si, OFFSET FLAT:dir_buffer
directory_write_sector:
    mov di, OFFSET FLAT:io_buffer
    mov cx, 256
    cld
    rep movsw
    mov ax, word ptr [dir_io_lba]
    add ax, word ptr [dir_io_sector_index]
    call disk_write_lba
    jc directory_write_sector_error
    inc word ptr [dir_io_sector_index]
    mov ax, word ptr [dir_io_sector_index]
    cmp ax, word ptr [fs_sectors_per_cluster]
    jb directory_write_sector
    pop es
    pop di
    pop si
    pop cx
    pop ax
    clc
    ret
directory_write_sector_error:
    pop es
    pop di
    pop si
    pop cx
    pop ax
    stc
    ret
directory_write_bad_cluster:
    stc
    ret

sync_entry_directory:
    cmp word ptr [dir_entry_cluster], 0
    je fs_sync_root
    mov ax, word ptr [dir_entry_cluster]
    call directory_write_cluster
    ret

# Resolve a DOS-style path. SI points at one token. path_mode=0 returns its
# parent cluster/name; path_mode=1 resolves the complete token as a directory.
# The path may be relative to cwd or absolute with A:\ or a leading slash.
path_resolve:
    push ax
    push bx
    push cx
    push dx
    push di
    mov byte ptr [path_error], 0
    mov byte ptr [path_had_component], 0
    mov byte ptr [path_trailing_separator], 0
    mov byte ptr [path_absolute], 0
    mov byte ptr [path_drive_explicit], 0
    mov al, byte ptr [current_drive]
    mov byte ptr [path_target_drive], al
    mov word ptr [path_result_parent], 0
    mov word ptr [path_result_cluster], 0

    mov al, byte ptr [si]
    cmp al, 'a'
    jb path_drive_check
    cmp al, 'z'
    ja path_drive_check
    sub al, 32
path_drive_check:
    cmp al, 'A'
    jb path_leading_separator
    cmp al, 'Z'
    ja path_leading_separator
    cmp byte ptr [si + 1], ':'
    jne path_leading_separator
    cmp al, 'A'
    je path_drive_a
    cmp al, 'C'
    jne path_bad_path
    mov byte ptr [path_target_drive], 1
    jmp path_drive_selected
path_drive_a:
    mov byte ptr [path_target_drive], 0
path_drive_selected:
    mov byte ptr [path_drive_explicit], 1
    add si, 2
    cmp byte ptr [si], '/'
    je path_drive_absolute
    cmp byte ptr [si], 0x5C
    je path_drive_absolute
    mov al, byte ptr [path_target_drive]
    cmp al, byte ptr [current_drive]
    je path_setup_work
    mov byte ptr [path_absolute], 1
    jmp path_setup_work
path_drive_absolute:
    mov byte ptr [path_absolute], 1
    inc si
    jmp path_setup_work
path_leading_separator:
    cmp byte ptr [si], '/'
    je path_root_absolute
    cmp byte ptr [si], 0x5C
    jne path_setup_work
path_root_absolute:
    mov byte ptr [path_absolute], 1
    inc si
path_setup_work:
    cmp byte ptr [path_target_drive], 0
    jne path_select_c_drive
    mov byte ptr [disk_drive], 0
    jmp path_check_loaded_drive
path_select_c_drive:
    mov byte ptr [disk_drive], 0x80
path_check_loaded_drive:
    mov al, byte ptr [disk_drive]
    cmp al, byte ptr [fs_loaded_drive]
    jne path_reload_volume
    cmp byte ptr [path_drive_explicit], 1
    jne path_drive_ready
path_reload_volume:
    call fs_init
path_drive_ready:
    cmp byte ptr [fs_ready], 1
    jne path_disk_error
    cmp byte ptr [path_absolute], 1
    je path_work_root
    call path_copy_cwd_to_work
    jmp path_scan_loop
path_work_root:
    mov byte ptr [path_work_depth], 0

path_scan_loop:
    cmp byte ptr [si], '/'
    je path_skip_separator
    cmp byte ptr [si], 0x5C
    jne path_scan_component
path_skip_separator:
    inc si
    mov byte ptr [path_trailing_separator], 1
    jmp path_scan_loop
path_scan_component:
    cmp byte ptr [si], 0
    je path_finish_directory
    cmp byte ptr [si], ' '
    je path_finish_directory
    mov byte ptr [path_trailing_separator], 0

    # Recognize the special DOS components . and .. before short-name parsing.
    cmp byte ptr [si], '.'
    jne path_parse_normal
    cmp byte ptr [si + 1], '.'
    je path_check_parent_component
    mov al, byte ptr [si + 1]
    cmp al, 0
    je path_single_dot
    cmp al, ' '
    je path_single_dot
    cmp al, '/'
    je path_single_dot
    cmp al, 0x5C
    je path_single_dot
    jmp path_parse_normal
path_check_parent_component:
    mov al, byte ptr [si + 2]
    cmp al, 0
    je path_parent_component
    cmp al, ' '
    je path_parent_component
    cmp al, '/'
    je path_parent_component
    cmp al, 0x5C
    je path_parent_component
    jmp path_parse_normal
path_single_dot:
    inc si
    mov byte ptr [path_special_component], 1
    jmp path_special_delimiter
path_parent_component:
    add si, 2
    mov byte ptr [path_special_component], 2
path_special_delimiter:
    mov byte ptr [path_separator_seen], 0
    cmp byte ptr [si], '/'
    je path_special_slash
    cmp byte ptr [si], 0x5C
    je path_special_slash
    cmp byte ptr [si], ' '
    jne path_special_done
    inc si
    call skip_spaces
    jmp path_special_done
path_special_slash:
    inc si
    mov byte ptr [path_separator_seen], 1
    mov byte ptr [path_trailing_separator], 1
path_special_done:
    mov byte ptr [path_had_component], 1
    cmp byte ptr [path_mode], 0
    jne path_apply_special
    cmp byte ptr [path_separator_seen], 1
    jne path_bad_path
path_apply_special:
    cmp byte ptr [path_special_component], 2
    jne path_scan_loop
    cmp byte ptr [path_work_depth], 0
    je path_scan_loop
    dec byte ptr [path_work_depth]
    jmp path_scan_loop

path_parse_normal:
    call parse_filename
    cmp byte ptr [filename_valid], 1
    jne path_bad_path
    mov byte ptr [path_had_component], 1
    cmp byte ptr [path_separator_seen], 1
    jne path_normal_final
    mov byte ptr [path_trailing_separator], 1
path_normal_directory:
    mov word ptr [path_scan_ptr], si
    call path_current_cluster
    mov word ptr [dir_search_cluster], ax
    call find_entry
    cmp byte ptr [dir_error], 0
    jne path_disk_error
    cmp byte ptr [dir_corrupt], 0
    jne path_corrupt
    cmp byte ptr [file_found], 1
    jne path_not_found
    mov di, word ptr [file_entry_ptr]
    test byte ptr [di + 11], 0x10
    jz path_not_found
    mov ax, word ptr [di + 26]
    cmp ax, 2
    jb path_corrupt
    cmp ax, word ptr [fs_max_cluster]
    ja path_corrupt
    mov word ptr [path_entry_cluster], ax
    call path_push_directory
    jc path_bad_path
    mov si, word ptr [path_scan_ptr]
    jmp path_scan_loop
path_normal_final:
    cmp byte ptr [path_mode], 1
    je path_normal_directory
    call path_current_cluster
    mov word ptr [path_result_parent], ax
    jmp path_resolve_done

path_finish_directory:
    cmp byte ptr [path_mode], 1
    jne path_bad_path
    call path_current_cluster
    mov word ptr [path_result_cluster], ax
    jmp path_resolve_done
path_bad_path:
    mov byte ptr [path_error], 1
    jmp path_resolve_done
path_not_found:
    mov byte ptr [path_error], 2
    jmp path_resolve_done
path_disk_error:
    mov byte ptr [path_error], 3
    jmp path_resolve_done
path_corrupt:
    mov byte ptr [path_error], 4
path_resolve_done:
    pop di
    pop dx
    pop cx
    pop bx
    pop ax
    ret

path_current_cluster:
    xor ax, ax
    cmp byte ptr [path_work_depth], 0
    je path_current_cluster_done
    movzx bx, byte ptr [path_work_depth]
    dec bx
    shl bx, 1
    mov ax, word ptr [path_work_clusters + bx]
path_current_cluster_done:
    ret

path_push_directory:
    mov al, byte ptr [path_work_depth]
    cmp al, MAX_PATH_DEPTH
    jae path_push_directory_full
    movzx bx, al
    mov dx, bx
    shl bx, 1
    mov ax, word ptr [path_entry_cluster]
    mov word ptr [path_work_clusters + bx], ax
    mov ax, dx
    mov cx, 11
    mul cx
    mov bx, ax
    mov di, OFFSET FLAT:path_work_names
    add di, bx
    mov si, OFFSET FLAT:filename_buf
    mov cx, 11
    cld
    rep movsb
    inc byte ptr [path_work_depth]
    clc
    ret
path_push_directory_full:
    stc
    ret

path_copy_cwd_to_work:
    push ax
    push cx
    push si
    push di
    mov al, byte ptr [cwd_depth]
    mov byte ptr [path_work_depth], al
    mov si, OFFSET FLAT:cwd_clusters
    mov di, OFFSET FLAT:path_work_clusters
    mov cx, MAX_PATH_DEPTH * 2
    cld
    rep movsb
    mov si, OFFSET FLAT:cwd_names
    mov di, OFFSET FLAT:path_work_names
    mov cx, MAX_PATH_DEPTH * 11
    rep movsb
    pop di
    pop si
    pop cx
    pop ax
    ret

path_copy_work_to_cwd:
    push ax
    push cx
    push si
    push di
    mov al, byte ptr [path_work_depth]
    mov byte ptr [cwd_depth], al
    mov si, OFFSET FLAT:path_work_clusters
    mov di, OFFSET FLAT:cwd_clusters
    mov cx, MAX_PATH_DEPTH * 2
    cld
    rep movsb
    mov si, OFFSET FLAT:path_work_names
    mov di, OFFSET FLAT:cwd_names
    mov cx, MAX_PATH_DEPTH * 11
    rep movsb
    pop di
    pop si
    pop cx
    pop ax
    ret

# Print A:\ followed by the components in path_work_names or cwd_names.
print_work_path:
    mov al, byte ptr [path_work_depth]
    mov byte ptr [path_print_depth], al
    mov al, byte ptr [path_target_drive]
    mov byte ptr [path_print_drive], al
    mov si, OFFSET FLAT:path_work_names
    jmp print_path_names
print_cwd_path:
    mov al, byte ptr [cwd_depth]
    mov byte ptr [path_print_depth], al
    mov al, byte ptr [current_drive]
    mov byte ptr [path_print_drive], al
    mov si, OFFSET FLAT:cwd_names
print_path_names:
    push ax
    push bx
    push cx
    push dx
    push si
    mov word ptr [path_print_names_ptr], si
    mov al, 'A'
    cmp byte ptr [path_print_drive], 0
    je print_path_drive_ready
    mov al, 'C'
print_path_drive_ready:
    call putc
    mov al, ':'
    call putc
    mov al, 0x5C
    call putc
    mov byte ptr [path_print_index], 0
print_path_names_loop:
    mov al, byte ptr [path_print_index]
    cmp al, byte ptr [path_print_depth]
    jae print_path_names_done
    test al, al
    jz print_path_names_component
    mov al, 0x5C
    call putc
print_path_names_component:
    movzx bx, byte ptr [path_print_index]
    mov ax, bx
    mov cx, 11
    mul cx
    mov si, word ptr [path_print_names_ptr]
    add si, ax
    call print_fat_name
    inc byte ptr [path_print_index]
    jmp print_path_names_loop
print_path_names_done:
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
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

handle_path_error:
    cmp byte ptr [path_error], 1
    je handle_bad_path
    cmp byte ptr [path_error], 2
    je handle_path_not_found
    cmp byte ptr [path_error], 3
    je handle_disk_error
    jmp handle_file_corrupt
handle_bad_path:
    mov si, OFFSET FLAT:bad_path_message
    call puts
    ret
handle_path_not_found:
    mov si, OFFSET FLAT:path_not_found_message
    call puts
    ret
handle_file_exists:
    mov si, OFFSET FLAT:file_exists_message
    call puts
    ret
handle_is_directory:
handle_delete_is_directory:
    mov si, OFFSET FLAT:not_a_file_message
    call puts
    ret
handle_not_directory:
    mov si, OFFSET FLAT:not_a_directory_message
    call puts
    ret
handle_directory_not_empty:
    mov si, OFFSET FLAT:directory_not_empty_message
    call puts
    ret
handle_directory_is_current:
    mov si, OFFSET FLAT:directory_current_message
    call puts
    ret
handle_rename_different_directory:
    mov si, OFFSET FLAT:rename_same_directory_message
    call puts
    ret
handle_directory_reserve_error:
    cmp byte ptr [dir_reserve_error], 1
    je handle_directory_full
    cmp byte ptr [dir_reserve_error], 2
    je handle_disk_full
    jmp handle_file_corrupt

handle_dir:
    call fs_init_current
    cmp byte ptr [fs_ready], 1
    jne handle_fs_unavailable
    mov si, OFFSET FLAT:input_buf
    add si, 3
    call skip_spaces
    mov byte ptr [path_mode], 1
    call path_resolve
    cmp byte ptr [path_error], 0
    jne handle_path_error
    mov ax, word ptr [path_result_cluster]
    mov word ptr [directory_list_cluster], ax
    mov si, OFFSET FLAT:dir_heading
    call puts
    call print_work_path
    call print_newline
    mov word ptr [directory_count], 0
    cmp word ptr [directory_list_cluster], 0
    jne handle_dir_subdirectory

    mov di, OFFSET FLAT:root_buffer
    mov cx, FAT12_ROOT_ENTRIES
handle_dir_root_loop:
    cmp byte ptr [di], 0
    je handle_dir_done
    cmp byte ptr [di], 0xE5
    je handle_dir_root_next
    cmp byte ptr [di], '.'
    je handle_dir_root_next
    mov al, byte ptr [di + 11]
    test al, 0x08
    jnz handle_dir_root_next
    inc word ptr [directory_count]
    call print_directory_entry
handle_dir_root_next:
    add di, 32
    loop handle_dir_root_loop
    jmp handle_dir_done

handle_dir_subdirectory:
    mov ax, word ptr [directory_list_cluster]
    cmp ax, 2
    jb handle_file_corrupt
    cmp ax, word ptr [fs_max_cluster]
    ja handle_file_corrupt
    mov word ptr [dir_scan_cluster], ax
    mov ax, word ptr [fs_cluster_count]
    mov word ptr [dir_scan_steps], ax
handle_dir_sub_cluster:
    mov ax, word ptr [dir_scan_cluster]
    call directory_load_cluster
    jc handle_disk_error
    mov di, OFFSET FLAT:dir_buffer
    mov cx, word ptr [fs_entries_per_cluster]
handle_dir_sub_loop:
    cmp byte ptr [di], 0
    je handle_dir_done
    cmp byte ptr [di], 0xE5
    je handle_dir_sub_next
    cmp byte ptr [di], '.'
    je handle_dir_sub_next
    mov al, byte ptr [di + 11]
    test al, 0x08
    jnz handle_dir_sub_next
    inc word ptr [directory_count]
    call print_directory_entry
handle_dir_sub_next:
    add di, 32
    loop handle_dir_sub_loop
    mov ax, word ptr [dir_scan_cluster]
    call fat_get
    cmp ax, FAT12_EOC_MIN
    jae handle_dir_done
    cmp ax, 2
    jb handle_file_corrupt
    cmp ax, word ptr [fs_max_cluster]
    ja handle_file_corrupt
    mov word ptr [dir_scan_cluster], ax
    dec word ptr [dir_scan_steps]
    jnz handle_dir_sub_cluster
    jmp handle_file_corrupt
handle_dir_done:
    cmp word ptr [directory_count], 0
    jne handle_dir_return
    mov si, OFFSET FLAT:dir_empty
    call puts
handle_dir_return:
    ret

print_directory_entry:
    push ax
    mov si, di
    call print_fat_name
    test byte ptr [di + 11], 0x10
    jz print_directory_entry_newline
    mov si, OFFSET FLAT:dir_entry_suffix
    call puts
print_directory_entry_newline:
    call print_newline
    pop ax
    ret

handle_cd:
    call fs_init_current
    cmp byte ptr [fs_ready], 1
    jne handle_fs_unavailable
    mov si, OFFSET FLAT:input_buf
    add si, 2
    call skip_spaces
    mov byte ptr [path_mode], 1
    call path_resolve
    cmp byte ptr [path_error], 0
    jne handle_path_error
    mov al, byte ptr [path_target_drive]
    mov byte ptr [current_drive], al
    call path_copy_work_to_cwd
    mov si, OFFSET FLAT:current_directory_prefix
    call puts
    call print_cwd_path
    call print_newline
    ret

handle_drive_a:
    mov byte ptr [path_target_drive], 0
    jmp handle_drive_switch
handle_drive_c:
    mov byte ptr [path_target_drive], 1
handle_drive_switch:
    cmp byte ptr [path_target_drive], 0
    jne handle_drive_switch_c
    mov byte ptr [disk_drive], 0
    jmp handle_drive_switch_load
handle_drive_switch_c:
    mov byte ptr [disk_drive], 0x80
handle_drive_switch_load:
    call fs_init
    cmp byte ptr [fs_ready], 1
    jne handle_fs_unavailable
    mov al, byte ptr [path_target_drive]
    mov byte ptr [current_drive], al
    mov byte ptr [cwd_depth], 0
    mov si, OFFSET FLAT:current_directory_prefix
    call puts
    call print_cwd_path
    call print_newline
    ret

handle_install_usage:
    mov si, OFFSET FLAT:install_usage_message
    call puts
    ret

# Install the resident boot sector and loaded kernel into C:'s reserved sectors.
handle_install:
    mov si, OFFSET FLAT:input_buf
    add si, 7
    call skip_spaces
    cmp byte ptr [si], 'C'
    jne handle_install_usage
    cmp byte ptr [si + 1], ':'
    jne handle_install_usage
    cmp byte ptr [si + 2], 0
    je handle_install_target
    cmp byte ptr [si + 2], 0x5C
    je handle_install_root_suffix
    cmp byte ptr [si + 2], '/'
    jne handle_install_usage
handle_install_root_suffix:
    cmp byte ptr [si + 3], 0
    jne handle_install_usage
handle_install_target:
    mov byte ptr [disk_drive], 0x80
    call fs_init
    cmp byte ptr [fs_ready], 1
    jne handle_install_bad_volume
    xor ax, ax
    call disk_read_lba
    jc handle_install_io_error
    cmp word ptr [io_buffer + 11], 512
    jne handle_install_bad_volume_restore
    cmp byte ptr [io_buffer + 13], FAT12_SECTORS_PER_CLUSTER_C
    jne handle_install_bad_volume_restore
    cmp word ptr [io_buffer + 14], 65
    jne handle_install_bad_volume_restore
    cmp byte ptr [io_buffer + 16], 2
    jne handle_install_bad_volume_restore
    cmp word ptr [io_buffer + 17], FAT12_ROOT_ENTRIES
    jne handle_install_bad_volume_restore
    cmp word ptr [io_buffer + 19], 8192
    jne handle_install_bad_volume_restore
    cmp byte ptr [io_buffer + 21], FAT12_MEDIA_C
    jne handle_install_bad_volume_restore
    cmp word ptr [io_buffer + 22], FAT12_FAT_SECTORS_C
    jne handle_install_bad_volume_restore
    cmp word ptr [io_buffer + 510], 0xAA55
    jne handle_install_bad_volume_restore

    # Save C:'s BPB sector, then copy executable boot code from the boot disk.
    push es
    xor ax, ax
    mov es, ax
    mov si, OFFSET FLAT:io_buffer
    mov di, OFFSET FLAT:install_boot_buffer
    mov cx, 256
    cld
    rep movsw
    pop es

    mov al, byte ptr [boot_bios_drive]
    mov byte ptr [disk_drive], al
    xor ax, ax
    call disk_read_lba
    jc handle_install_io_error
    push es
    xor ax, ax
    mov es, ax
    mov si, OFFSET FLAT:io_buffer
    mov di, OFFSET FLAT:install_boot_buffer
    mov cx, 3
    cld
    rep movsb
    mov si, OFFSET FLAT:io_buffer + 62
    mov di, OFFSET FLAT:install_boot_buffer + 62
    mov cx, 450
    rep movsb
    pop es

    # Copy all 64 reserved kernel sectors from the boot medium to C: first;
    # replace the target boot sector only after the kernel transfer succeeds.
    mov word ptr [install_lba], 1
    mov word ptr [install_sector_count], 64
handle_install_kernel_loop:
    mov al, byte ptr [boot_bios_drive]
    mov byte ptr [disk_drive], al
    mov ax, word ptr [install_lba]
    call disk_read_lba
    jc handle_install_io_error
    mov byte ptr [disk_drive], 0x80
    mov ax, word ptr [install_lba]
    call disk_write_lba
    jc handle_install_io_error
    inc word ptr [install_lba]
    dec word ptr [install_sector_count]
    jnz handle_install_kernel_loop

    mov byte ptr [disk_drive], 0x80
    push es
    xor ax, ax
    mov es, ax
    mov si, OFFSET FLAT:install_boot_buffer
    mov di, OFFSET FLAT:io_buffer
    mov cx, 256
    cld
    rep movsw
    pop es
    xor ax, ax
    call disk_write_lba
    jc handle_install_io_error

    call fs_init_current
    mov si, OFFSET FLAT:install_success_message
    call puts
    ret
handle_install_bad_volume_restore:
handle_install_bad_volume:
    call fs_init_current
    mov si, OFFSET FLAT:install_bad_volume_message
    call puts
    ret
handle_install_io_error:
    call fs_init_current
    jmp handle_disk_error

handle_mkdir_md:
    mov byte ptr [file_command_length], 2
    jmp handle_mkdir_common
handle_mkdir_mkdir:
    mov byte ptr [file_command_length], 5
handle_mkdir_common:
    call fs_init_current
    cmp byte ptr [fs_ready], 1
    jne handle_fs_unavailable
    mov si, OFFSET FLAT:input_buf
    xor bx, bx
    mov bl, byte ptr [file_command_length]
    add si, bx
    call skip_spaces
    cmp byte ptr [si], 0
    je handle_directory_usage
    mov byte ptr [path_mode], 0
    call path_resolve
    cmp byte ptr [path_error], 0
    jne handle_path_error
    mov ax, word ptr [path_result_parent]
    mov word ptr [dir_search_cluster], ax
    mov word ptr [new_directory_parent], ax
    call find_entry
    cmp byte ptr [dir_error], 0
    jne handle_disk_error
    cmp byte ptr [dir_corrupt], 0
    jne handle_file_corrupt
    cmp byte ptr [file_found], 1
    je handle_file_exists
    call directory_reserve_entry
    jc handle_directory_reserve_error

    call allocate_cluster
    jc handle_disk_full
    mov word ptr [new_directory_cluster], ax
    mov di, OFFSET FLAT:io_buffer
    xor ax, ax
    mov cx, 256
    cld
    rep stosw

    mov di, OFFSET FLAT:io_buffer
    mov si, OFFSET FLAT:dot_name
    mov cx, 11
    rep movsb
    mov byte ptr [io_buffer + 11], 0x10
    mov word ptr [io_buffer + 16], 0x0021
    mov word ptr [io_buffer + 24], 0x0021
    mov ax, word ptr [new_directory_cluster]
    mov word ptr [io_buffer + 26], ax

    mov di, OFFSET FLAT:io_buffer + 32
    mov si, OFFSET FLAT:dotdot_name
    mov cx, 11
    rep movsb
    mov byte ptr [io_buffer + 43], 0x10
    mov word ptr [io_buffer + 48], 0x0021
    mov word ptr [io_buffer + 56], 0x0021
    mov ax, word ptr [new_directory_parent]
    mov word ptr [io_buffer + 58], ax

    mov ax, word ptr [new_directory_cluster]
    call cluster_to_lba
    mov word ptr [dir_io_lba], ax
    call disk_write_lba
    jc handle_mkdir_rollback
    cmp word ptr [fs_sectors_per_cluster], 1
    je handle_mkdir_cluster_written
    mov di, OFFSET FLAT:io_buffer
    xor ax, ax
    mov cx, 256
    cld
    rep stosw
    mov ax, word ptr [dir_io_lba]
    inc ax
    call disk_write_lba
    jc handle_mkdir_rollback
handle_mkdir_cluster_written:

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
    mov byte ptr [di + 11], 0x10
    mov word ptr [di + 16], 0x0021
    mov word ptr [di + 24], 0x0021
    mov ax, word ptr [new_directory_cluster]
    mov word ptr [di + 26], ax

    call fs_sync_fat
    jc handle_disk_error
    call sync_entry_directory
    jc handle_disk_error
    mov si, OFFSET FLAT:directory_created_prefix
    call puts
    mov si, OFFSET FLAT:filename_buf
    call print_fat_name
    call print_newline
    ret
handle_mkdir_rollback:
    mov ax, word ptr [new_directory_cluster]
    call free_chain
    jmp handle_disk_error

handle_rmdir_rd:
    mov byte ptr [file_command_length], 2
    jmp handle_rmdir_common
handle_rmdir_rmdir:
    mov byte ptr [file_command_length], 5
handle_rmdir_common:
    call fs_init_current
    cmp byte ptr [fs_ready], 1
    jne handle_fs_unavailable
    mov si, OFFSET FLAT:input_buf
    xor bx, bx
    mov bl, byte ptr [file_command_length]
    add si, bx
    call skip_spaces
    cmp byte ptr [si], 0
    je handle_directory_usage
    mov byte ptr [path_mode], 0
    call path_resolve
    cmp byte ptr [path_error], 0
    jne handle_path_error
    mov ax, word ptr [path_result_parent]
    mov word ptr [dir_search_cluster], ax
    call find_entry
    cmp byte ptr [dir_error], 0
    jne handle_disk_error
    cmp byte ptr [dir_corrupt], 0
    jne handle_file_corrupt
    cmp byte ptr [file_found], 1
    jne handle_file_not_found
    mov di, word ptr [file_entry_ptr]
    test byte ptr [di + 11], 0x10
    jz handle_not_directory
    mov ax, word ptr [di + 26]
    cmp ax, 2
    jb handle_file_corrupt
    cmp ax, word ptr [fs_max_cluster]
    ja handle_file_corrupt
    mov word ptr [rd_target_cluster], ax
    mov byte ptr [cwd_scan_index], 0
handle_rmdir_check_cwd:
    mov al, byte ptr [cwd_scan_index]
    cmp al, byte ptr [cwd_depth]
    jae handle_rmdir_check_empty
    movzx bx, al
    shl bx, 1
    mov ax, word ptr [cwd_clusters + bx]
    cmp ax, word ptr [rd_target_cluster]
    je handle_directory_is_current
    inc byte ptr [cwd_scan_index]
    jmp handle_rmdir_check_cwd
handle_rmdir_check_empty:
    call directory_is_empty
    cmp byte ptr [dir_error], 0
    jne handle_disk_error
    cmp byte ptr [dir_corrupt], 0
    jne handle_file_corrupt
    cmp byte ptr [dir_empty_result], 1
    jne handle_directory_not_empty
    mov ax, word ptr [rd_target_cluster]
    call free_chain

    # The emptiness scan uses dir_buffer, so reacquire the parent entry before
    # marking it deleted (the parent may itself be a subdirectory).
    mov ax, word ptr [path_result_parent]
    mov word ptr [dir_search_cluster], ax
    call find_entry
    cmp byte ptr [dir_error], 0
    jne handle_disk_error
    cmp byte ptr [file_found], 1
    jne handle_file_not_found
    mov di, word ptr [file_entry_ptr]
    mov byte ptr [di], 0xE5
    call fs_sync_fat
    jc handle_disk_error
    call sync_entry_directory
    jc handle_disk_error
    mov si, OFFSET FLAT:directory_removed_prefix
    call puts
    mov si, OFFSET FLAT:filename_buf
    call print_fat_name
    call print_newline
    ret

handle_directory_usage:
    mov si, OFFSET FLAT:directory_usage
    call puts
    ret

# Test the directory chain named by rd_target_cluster. Dot entries are ignored.
directory_is_empty:
    mov byte ptr [dir_error], 0
    mov byte ptr [dir_corrupt], 0
    mov byte ptr [dir_empty_result], 1
    mov ax, word ptr [rd_target_cluster]
    cmp ax, 2
    jb directory_is_empty_corrupt
    cmp ax, word ptr [fs_max_cluster]
    ja directory_is_empty_corrupt
    mov word ptr [dir_scan_cluster], ax
    mov ax, word ptr [fs_cluster_count]
    mov word ptr [dir_scan_steps], ax
directory_is_empty_cluster:
    mov ax, word ptr [dir_scan_cluster]
    call directory_load_cluster
    jc directory_is_empty_disk_error
    mov di, OFFSET FLAT:dir_buffer
    mov cx, word ptr [fs_entries_per_cluster]
directory_is_empty_entry:
    cmp byte ptr [di], 0
    je directory_is_empty_done
    cmp byte ptr [di], 0xE5
    je directory_is_empty_next
    cmp byte ptr [di], '.'
    je directory_is_empty_next
    cmp byte ptr [di + 11], 0x0F
    je directory_is_empty_next
    mov byte ptr [dir_empty_result], 0
    ret
directory_is_empty_next:
    add di, 32
    loop directory_is_empty_entry
    mov ax, word ptr [dir_scan_cluster]
    call fat_get
    cmp ax, FAT12_EOC_MIN
    jae directory_is_empty_done
    cmp ax, 2
    jb directory_is_empty_corrupt
    cmp ax, word ptr [fs_max_cluster]
    ja directory_is_empty_corrupt
    mov word ptr [dir_scan_cluster], ax
    dec word ptr [dir_scan_steps]
    jnz directory_is_empty_cluster
directory_is_empty_corrupt:
    mov byte ptr [dir_corrupt], 1
    ret
directory_is_empty_disk_error:
    mov byte ptr [dir_error], 1
    ret
directory_is_empty_done:
    ret

handle_type:
    mov byte ptr [file_command_length], 4
    jmp handle_type_common
handle_cat:
    mov byte ptr [file_command_length], 3
handle_type_common:
    call fs_init_current
    cmp byte ptr [fs_ready], 1
    jne handle_fs_unavailable
    mov si, OFFSET FLAT:input_raw_buf
    call skip_spaces
    xor bx, bx
    mov bl, byte ptr [file_command_length]
    add si, bx
    call skip_spaces
    mov byte ptr [path_mode], 0
    call path_resolve
    cmp byte ptr [path_error], 0
    jne handle_path_error
    mov ax, word ptr [path_result_parent]
    mov word ptr [dir_search_cluster], ax
    call find_entry
    cmp byte ptr [dir_error], 0
    jne handle_disk_error
    cmp byte ptr [dir_corrupt], 0
    jne handle_file_corrupt
    cmp byte ptr [file_found], 1
    jne handle_file_not_found
    mov di, word ptr [file_entry_ptr]
    test byte ptr [di + 11], 0x10
    jnz handle_is_directory

    mov di, word ptr [file_entry_ptr]
    mov ax, word ptr [di + 26]
    mov word ptr [file_cluster], ax
    mov word ptr [file_cluster_sector], 0
    mov ax, word ptr [di + 28]
    mov word ptr [file_remaining_low], ax
    mov ax, word ptr [di + 30]
    mov word ptr [file_remaining_high], ax
    mov ax, word ptr [fs_cluster_count]
    mov word ptr [file_chain_steps], ax
    mov ax, word ptr [file_remaining_low]
    or ax, word ptr [file_remaining_high]
    jz handle_type_empty

handle_type_read_cluster:
    cmp word ptr [file_chain_steps], 0
    je handle_file_corrupt
    mov ax, word ptr [file_cluster]
    cmp ax, 2
    jb handle_file_corrupt
    cmp ax, word ptr [fs_max_cluster]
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
    call cluster_to_lba
    add ax, word ptr [file_cluster_sector]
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

    mov ax, word ptr [file_cluster_sector]
    inc ax
    cmp ax, word ptr [fs_sectors_per_cluster]
    jae handle_type_next_cluster
    mov word ptr [file_cluster_sector], ax
    jmp handle_type_read_cluster
handle_type_next_cluster:
    mov word ptr [file_cluster_sector], 0
    mov ax, word ptr [file_cluster]
    call fat_get
    cmp ax, FAT12_EOC_MIN
    jae handle_file_corrupt
    cmp ax, 2
    jb handle_file_corrupt
    cmp ax, word ptr [fs_max_cluster]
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
    call fs_init_current
    cmp byte ptr [fs_ready], 1
    jne handle_fs_unavailable
    mov si, OFFSET FLAT:input_raw_buf
    call skip_spaces
    add si, 5
    call skip_spaces
    mov byte ptr [path_mode], 0
    call path_resolve
    cmp byte ptr [path_error], 0
    jne handle_path_error
    mov word ptr [file_content_ptr], si
    mov ax, word ptr [path_result_parent]
    mov word ptr [dir_search_cluster], ax

    call find_entry
    cmp byte ptr [dir_error], 0
    jne handle_disk_error
    cmp byte ptr [dir_corrupt], 0
    jne handle_file_corrupt
    cmp byte ptr [file_found], 1
    je handle_write_existing
    call directory_reserve_entry
    jc handle_directory_reserve_error
    mov word ptr [old_file_cluster], 0
    jmp handle_write_allocate
handle_write_existing:
    mov di, word ptr [file_entry_ptr]
    test byte ptr [di + 11], 0x10
    jnz handle_is_directory
    mov ax, word ptr [di + 26]
    mov word ptr [old_file_cluster], ax

handle_write_allocate:
    # Directory lookup may have used io_buffer, so stage the write payload only
    # after the destination entry has been located and reserved.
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
    mov word ptr [file_cluster], 0
    cmp word ptr [file_size], 0
    je handle_write_update_entry
    call allocate_cluster
    jc handle_disk_full
    mov word ptr [file_cluster], ax
    call cluster_to_lba
    mov word ptr [dir_io_lba], ax
    call disk_write_lba
    jc handle_write_rollback
    cmp word ptr [fs_sectors_per_cluster], 1
    je handle_write_update_entry
    mov di, OFFSET FLAT:io_buffer
    xor ax, ax
    mov cx, 256
    cld
    rep stosw
    mov ax, word ptr [dir_io_lba]
    inc ax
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
    call sync_entry_directory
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
    call fs_init_current
    cmp byte ptr [fs_ready], 1
    jne handle_fs_unavailable
    mov si, OFFSET FLAT:input_raw_buf
    call skip_spaces
    add si, 3
    call skip_spaces
    mov byte ptr [path_mode], 0
    call path_resolve
    cmp byte ptr [path_error], 0
    jne handle_path_error
    mov ax, word ptr [path_result_parent]
    mov word ptr [dir_search_cluster], ax
    call find_entry
    cmp byte ptr [dir_error], 0
    jne handle_disk_error
    cmp byte ptr [dir_corrupt], 0
    jne handle_file_corrupt
    cmp byte ptr [file_found], 1
    jne handle_file_not_found
    mov di, word ptr [file_entry_ptr]
    test byte ptr [di + 11], 0x10
    jnz handle_delete_is_directory
    mov ax, word ptr [di + 26]
    call free_chain
    mov di, word ptr [file_entry_ptr]
    mov byte ptr [di], 0xE5
    call fs_sync_fat
    jc handle_disk_error
    call sync_entry_directory
    jc handle_disk_error
    mov si, OFFSET FLAT:file_deleted_prefix
    call puts
    mov si, OFFSET FLAT:filename_buf
    call print_fat_name
    call print_newline
    ret

handle_copy:
    mov byte ptr [file_command_length], 4
    call fs_init_current
    cmp byte ptr [fs_ready], 1
    jne handle_fs_unavailable
    mov si, OFFSET FLAT:input_buf
    add si, 4
    call skip_spaces
    cmp byte ptr [si], 0
    je handle_two_path_usage
    mov byte ptr [path_mode], 0
    call path_resolve
    cmp byte ptr [path_error], 0
    jne handle_path_error
    mov word ptr [copy_dest_input_ptr], si
    mov al, byte ptr [path_target_drive]
    mov byte ptr [copy_src_drive], al
    mov ax, word ptr [path_result_parent]
    mov word ptr [copy_src_parent], ax
    mov word ptr [dir_search_cluster], ax
    call find_entry
    cmp byte ptr [dir_error], 0
    jne handle_disk_error
    cmp byte ptr [dir_corrupt], 0
    jne handle_file_corrupt
    cmp byte ptr [file_found], 1
    jne handle_file_not_found
    mov di, word ptr [file_entry_ptr]
    test byte ptr [di + 11], 0x10
    jnz handle_is_directory
    mov ax, word ptr [di + 26]
    mov word ptr [copy_src_cluster], ax
    mov ax, word ptr [di + 28]
    mov word ptr [copy_src_size_low], ax
    mov ax, word ptr [di + 30]
    mov word ptr [copy_src_size_high], ax
    mov si, OFFSET FLAT:filename_buf
    mov di, OFFSET FLAT:copy_src_name
    mov cx, 11
    cld
    rep movsb

    mov al, byte ptr [disk_drive]
    mov byte ptr [copy_src_bios_drive], al
    mov ax, word ptr [fs_sectors_per_cluster]
    mov word ptr [copy_src_sectors_per_cluster], ax
    mov ax, word ptr [fs_data_lba]
    mov word ptr [copy_src_data_lba], ax
    mov ax, word ptr [fs_fat1_lba]
    mov word ptr [copy_src_fat_lba], ax
    mov ax, word ptr [fs_max_cluster]
    mov word ptr [copy_src_max_cluster], ax
    mov ax, word ptr [fs_cluster_count]
    mov word ptr [copy_src_cluster_count], ax

    mov si, word ptr [copy_dest_input_ptr]
    mov byte ptr [path_mode], 0
    call path_resolve
    cmp byte ptr [path_error], 0
    je handle_copy_destination_file_path
    cmp byte ptr [path_trailing_separator], 1
    jne handle_path_error
    mov si, word ptr [copy_dest_input_ptr]
    mov byte ptr [path_mode], 1
    call path_resolve
    cmp byte ptr [path_error], 0
    jne handle_path_error
    mov ax, word ptr [path_result_cluster]
    mov word ptr [copy_dest_parent], ax
    mov si, OFFSET FLAT:copy_src_name
    mov di, OFFSET FLAT:filename_buf
    mov cx, 11
    rep movsb
    jmp handle_copy_find_destination
handle_copy_destination_file_path:
    mov ax, word ptr [path_result_parent]
    mov word ptr [copy_dest_parent], ax
handle_copy_find_destination:
    mov al, byte ptr [path_target_drive]
    mov byte ptr [copy_dest_drive], al
    mov al, byte ptr [disk_drive]
    mov byte ptr [copy_dest_bios_drive], al
    mov ax, word ptr [copy_dest_parent]
    mov word ptr [dir_search_cluster], ax
    call find_entry
    cmp byte ptr [dir_error], 0
    jne handle_disk_error
    cmp byte ptr [dir_corrupt], 0
    jne handle_file_corrupt
    cmp byte ptr [file_found], 1
    jne handle_copy_destination_missing
    mov di, word ptr [file_entry_ptr]
    test byte ptr [di + 11], 0x10
    jz handle_copy_destination_file
    mov ax, word ptr [di + 26]
    cmp ax, 2
    jb handle_file_corrupt
    cmp ax, word ptr [fs_max_cluster]
    ja handle_file_corrupt
    mov word ptr [copy_dest_parent], ax
    mov si, OFFSET FLAT:copy_src_name
    mov di, OFFSET FLAT:filename_buf
    mov cx, 11
    rep movsb
    mov word ptr [dir_search_cluster], ax
    call find_entry
    cmp byte ptr [dir_error], 0
    jne handle_disk_error
    cmp byte ptr [dir_corrupt], 0
    jne handle_file_corrupt
    cmp byte ptr [file_found], 1
    je handle_copy_destination_file
    jmp handle_copy_destination_missing
handle_copy_destination_file:
    mov di, word ptr [file_entry_ptr]
    test byte ptr [di + 11], 0x10
    jnz handle_is_directory
    mov al, byte ptr [copy_dest_drive]
    cmp al, byte ptr [copy_src_drive]
    jne handle_copy_save_existing
    mov ax, word ptr [copy_dest_parent]
    cmp ax, word ptr [copy_src_parent]
    jne handle_copy_save_existing
    mov si, OFFSET FLAT:filename_buf
    mov di, OFFSET FLAT:copy_src_name
    mov cx, 11
    repe cmpsb
    je handle_copy_same_file
handle_copy_save_existing:
    mov di, word ptr [file_entry_ptr]
    mov ax, word ptr [di + 26]
    mov word ptr [copy_old_dest_cluster], ax
    mov byte ptr [copy_dest_exists], 1
    jmp handle_copy_begin
handle_copy_destination_missing:
    mov word ptr [copy_old_dest_cluster], 0
    mov byte ptr [copy_dest_exists], 0
    call directory_reserve_entry
    jc handle_directory_reserve_error
handle_copy_begin:
    mov byte ptr [copy_error], 0
    mov al, byte ptr [copy_src_drive]
    cmp al, byte ptr [copy_dest_drive]
    je handle_copy_begin_same_drive
    call copy_file_chain_cross_drive
    jmp handle_copy_begin_check
handle_copy_begin_same_drive:
    call copy_file_chain
handle_copy_begin_check:
    cmp byte ptr [copy_error], 0
    jne handle_copy_chain_error
    mov ax, word ptr [copy_old_dest_cluster]
    call free_chain

    mov ax, word ptr [copy_new_first]
    mov word ptr [file_cluster], ax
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
    mov word ptr [di + 16], 0x0021
    mov word ptr [di + 24], 0x0021
    mov ax, word ptr [file_cluster]
    mov word ptr [di + 26], ax
    mov ax, word ptr [copy_src_size_low]
    mov word ptr [di + 28], ax
    mov ax, word ptr [copy_src_size_high]
    mov word ptr [di + 30], ax

    call fs_sync_fat
    jc handle_disk_error
    call sync_entry_directory
    jc handle_disk_error
    mov si, OFFSET FLAT:file_copied_prefix
    call puts
    mov si, OFFSET FLAT:filename_buf
    call print_fat_name
    call print_newline
    ret
handle_copy_same_file:
    mov si, OFFSET FLAT:copy_same_file_message
    call puts
    ret
handle_copy_chain_error:
    mov ax, word ptr [copy_new_first]
    call free_chain
    cmp byte ptr [copy_error], 1
    je handle_disk_error
    cmp byte ptr [copy_error], 2
    je handle_disk_full
    jmp handle_file_corrupt

# Allocate a distinct chain and duplicate every source data sector.
copy_file_chain:
    mov word ptr [copy_new_first], 0
    mov word ptr [copy_new_prev], 0
    mov ax, word ptr [copy_src_size_low]
    mov word ptr [copy_remaining_low], ax
    mov ax, word ptr [copy_src_size_high]
    mov word ptr [copy_remaining_high], ax
    mov ax, word ptr [fs_cluster_count]
    mov word ptr [copy_chain_steps], ax
    mov ax, word ptr [copy_remaining_low]
    or ax, word ptr [copy_remaining_high]
    jz copy_file_chain_done
copy_file_chain_cluster:
    cmp word ptr [copy_chain_steps], 0
    je copy_file_chain_corrupt
    mov ax, word ptr [copy_src_cluster]
    cmp ax, 2
    jb copy_file_chain_corrupt
    cmp ax, word ptr [fs_max_cluster]
    ja copy_file_chain_corrupt
    call allocate_cluster
    jc copy_file_chain_full
    mov word ptr [copy_new_cluster], ax
    cmp word ptr [copy_new_first], 0
    jne copy_file_chain_link
    mov word ptr [copy_new_first], ax
    jmp copy_file_chain_read
copy_file_chain_link:
    mov ax, word ptr [copy_new_prev]
    mov dx, word ptr [copy_new_cluster]
    call fat_set
copy_file_chain_read:
    mov ax, word ptr [copy_src_cluster]
    call cluster_to_lba
    mov word ptr [copy_src_lba], ax
    mov ax, word ptr [copy_new_cluster]
    call cluster_to_lba
    mov word ptr [copy_dest_lba], ax
    mov word ptr [copy_sector_index], 0
copy_file_chain_sector:
    mov ax, word ptr [copy_src_lba]
    add ax, word ptr [copy_sector_index]
    call disk_read_lba
    jc copy_file_chain_disk_error
    mov ax, word ptr [copy_dest_lba]
    add ax, word ptr [copy_sector_index]
    call disk_write_lba
    jc copy_file_chain_disk_error
    inc word ptr [copy_sector_index]
    mov ax, word ptr [copy_sector_index]
    cmp ax, word ptr [fs_sectors_per_cluster]
    jb copy_file_chain_sector

    mov ax, word ptr [fs_sectors_per_cluster]
    shl ax, 9
    cmp word ptr [copy_remaining_high], 0
    jne copy_file_chain_more
    cmp word ptr [copy_remaining_low], ax
    jbe copy_file_chain_done
copy_file_chain_more:
    mov ax, word ptr [fs_sectors_per_cluster]
    shl ax, 9
    sub word ptr [copy_remaining_low], ax
    sbb word ptr [copy_remaining_high], 0
    mov ax, word ptr [copy_src_cluster]
    call fat_get
    cmp ax, FAT12_EOC_MIN
    jae copy_file_chain_corrupt
    cmp ax, 2
    jb copy_file_chain_corrupt
    cmp ax, word ptr [fs_max_cluster]
    ja copy_file_chain_corrupt
    mov word ptr [copy_src_cluster], ax
    mov ax, word ptr [copy_new_cluster]
    mov word ptr [copy_new_prev], ax
    dec word ptr [copy_chain_steps]
    jmp copy_file_chain_cluster
copy_file_chain_done:
    mov byte ptr [copy_error], 0
    ret
copy_file_chain_disk_error:
    mov byte ptr [copy_error], 1
    ret
copy_file_chain_full:
    mov byte ptr [copy_error], 2
    ret
copy_file_chain_corrupt:
    mov byte ptr [copy_error], 3
    ret

# Copy across A: and C: without replacing the destination's active FAT cache.
# Source FAT links are fetched directly from the source disk, while io_buffer
# streams one sector at a time between the two devices.
copy_file_chain_cross_drive:
    mov word ptr [copy_new_first], 0
    mov word ptr [copy_new_prev], 0
    mov word ptr [copy_src_sector_index], 0
    mov word ptr [copy_dest_sector_index], 0
    mov word ptr [copy_sector_remaining], 0

    # Convert the 32-bit file size to a sector count: high * 128 + ceil(low/512).
    mov ax, word ptr [copy_src_size_high]
    mov bx, 128
    mul bx
    test dx, dx
    jnz copy_file_chain_cross_corrupt
    mov word ptr [copy_sector_remaining], ax
    mov ax, word ptr [copy_src_size_low]
    mov dx, ax
    and dx, 0x01FF
    shr ax, 9
    test dx, dx
    jz copy_file_chain_cross_size_ready
    inc ax
copy_file_chain_cross_size_ready:
    add word ptr [copy_sector_remaining], ax
    jc copy_file_chain_cross_corrupt
    cmp word ptr [copy_sector_remaining], 0
    je copy_file_chain_cross_done
    mov ax, word ptr [copy_src_cluster_count]
    mov bx, word ptr [copy_src_sectors_per_cluster]
    mul bx
    test dx, dx
    jnz copy_file_chain_cross_corrupt
    cmp word ptr [copy_sector_remaining], ax
    ja copy_file_chain_cross_corrupt

    mov ax, word ptr [copy_src_cluster]
    cmp ax, 2
    jb copy_file_chain_cross_corrupt
    cmp ax, word ptr [copy_src_max_cluster]
    ja copy_file_chain_cross_corrupt
    mov ax, word ptr [copy_src_cluster_count]
    mov word ptr [copy_src_chain_steps], ax
    call copy_file_chain_cross_allocate
    jc copy_file_chain_cross_full

copy_file_chain_cross_sector:
    cmp word ptr [copy_sector_remaining], 0
    je copy_file_chain_cross_done
    mov ax, word ptr [copy_src_cluster]
    cmp ax, 2
    jb copy_file_chain_cross_corrupt
    cmp ax, word ptr [copy_src_max_cluster]
    ja copy_file_chain_cross_corrupt

    # Source LBA = data start + cluster offset + sector-in-cluster.
    sub ax, 2
    mov bx, word ptr [copy_src_sectors_per_cluster]
    mul bx
    test dx, dx
    jnz copy_file_chain_cross_corrupt
    add ax, word ptr [copy_src_data_lba]
    jc copy_file_chain_cross_corrupt
    add ax, word ptr [copy_src_sector_index]
    jc copy_file_chain_cross_corrupt
    mov word ptr [copy_src_lba], ax

    mov al, byte ptr [copy_src_bios_drive]
    mov byte ptr [disk_drive], al
    mov ax, word ptr [copy_src_lba]
    call disk_read_lba
    jc copy_file_chain_cross_disk_error

    # cluster_to_lba uses the still-loaded destination geometry.
    mov ax, word ptr [copy_dest_cluster]
    call cluster_to_lba
    add ax, word ptr [copy_dest_sector_index]
    jc copy_file_chain_cross_corrupt
    mov word ptr [copy_dest_lba], ax
    mov al, byte ptr [copy_dest_bios_drive]
    mov byte ptr [disk_drive], al
    mov ax, word ptr [copy_dest_lba]
    call disk_write_lba
    jc copy_file_chain_cross_disk_error

    dec word ptr [copy_sector_remaining]
    jz copy_file_chain_cross_done

    inc word ptr [copy_src_sector_index]
    mov ax, word ptr [copy_src_sector_index]
    cmp ax, word ptr [copy_src_sectors_per_cluster]
    jb copy_file_chain_cross_source_ready
    mov word ptr [copy_src_sector_index], 0
    dec word ptr [copy_src_chain_steps]
    jz copy_file_chain_cross_corrupt
    call copy_file_chain_cross_get_next
    jc copy_file_chain_cross_disk_error
    mov ax, word ptr [copy_src_next_cluster]
    cmp ax, FAT12_EOC_MIN
    jae copy_file_chain_cross_corrupt
    cmp ax, 2
    jb copy_file_chain_cross_corrupt
    cmp ax, word ptr [copy_src_max_cluster]
    ja copy_file_chain_cross_corrupt
    mov word ptr [copy_src_cluster], ax
copy_file_chain_cross_source_ready:
    inc word ptr [copy_dest_sector_index]
    mov ax, word ptr [copy_dest_sector_index]
    cmp ax, word ptr [fs_sectors_per_cluster]
    jb copy_file_chain_cross_sector
    call copy_file_chain_cross_allocate
    jc copy_file_chain_cross_full
    jmp copy_file_chain_cross_sector

# Allocate and append one target cluster; CF means the destination is full.
copy_file_chain_cross_allocate:
    call allocate_cluster
    jc copy_file_chain_cross_allocate_failed
    mov word ptr [copy_new_cluster], ax
    cmp word ptr [copy_new_first], 0
    jne copy_file_chain_cross_link
    mov word ptr [copy_new_first], ax
    jmp copy_file_chain_cross_linked
copy_file_chain_cross_link:
    mov ax, word ptr [copy_new_prev]
    mov dx, word ptr [copy_new_cluster]
    call fat_set
copy_file_chain_cross_linked:
    mov ax, word ptr [copy_new_cluster]
    mov word ptr [copy_new_prev], ax
    mov word ptr [copy_dest_cluster], ax
    mov word ptr [copy_dest_sector_index], 0
    clc
    ret
copy_file_chain_cross_allocate_failed:
    stc
    ret

# Read the next cluster from the source FAT1 without disturbing destination FAT.
# Returns AX in copy_src_next_cluster and CF on a BIOS read error.
copy_file_chain_cross_get_next:
    mov ax, word ptr [copy_src_cluster]
    mov bx, ax
    shr bx, 1
    add bx, ax
    mov word ptr [copy_src_fat_offset], bx
    mov ax, bx
    shr ax, 9
    add ax, word ptr [copy_src_fat_lba]
    jc copy_file_chain_cross_fat_error
    mov word ptr [copy_src_lba], ax
    mov al, byte ptr [copy_src_bios_drive]
    mov byte ptr [disk_drive], al
    mov ax, word ptr [copy_src_lba]
    call disk_read_lba
    jc copy_file_chain_cross_fat_error

    mov bx, word ptr [copy_src_fat_offset]
    and bx, 0x01FF
    mov al, byte ptr [io_buffer + bx]
    mov byte ptr [copy_src_fat_byte0], al
    cmp bx, 511
    jne copy_file_chain_cross_fat_same_sector
    mov ax, word ptr [copy_src_fat_offset]
    shr ax, 9
    inc ax
    add ax, word ptr [copy_src_fat_lba]
    jc copy_file_chain_cross_fat_error
    call disk_read_lba
    jc copy_file_chain_cross_fat_error
    mov al, byte ptr [io_buffer]
    mov byte ptr [copy_src_fat_byte1], al
    jmp copy_file_chain_cross_fat_decode
copy_file_chain_cross_fat_same_sector:
    inc bx
    mov al, byte ptr [io_buffer + bx]
    mov byte ptr [copy_src_fat_byte1], al
copy_file_chain_cross_fat_decode:
    xor ax, ax
    mov al, byte ptr [copy_src_fat_byte0]
    xor dx, dx
    mov dl, byte ptr [copy_src_fat_byte1]
    shl dx, 8
    or ax, dx
    mov dx, word ptr [copy_src_cluster]
    test dx, 1
    jz copy_file_chain_cross_fat_even
    shr ax, 4
copy_file_chain_cross_fat_even:
    and ax, 0x0FFF
    mov word ptr [copy_src_next_cluster], ax
    clc
    ret
copy_file_chain_cross_fat_error:
    stc
    ret

copy_file_chain_cross_done:
    mov al, byte ptr [copy_dest_bios_drive]
    mov byte ptr [disk_drive], al
    mov byte ptr [copy_error], 0
    ret
copy_file_chain_cross_disk_error:
    mov byte ptr [copy_error], 1
    jmp copy_file_chain_cross_restore_drive
copy_file_chain_cross_full:
    mov byte ptr [copy_error], 2
    jmp copy_file_chain_cross_restore_drive
copy_file_chain_cross_corrupt:
    mov byte ptr [copy_error], 3
copy_file_chain_cross_restore_drive:
    mov al, byte ptr [copy_dest_bios_drive]
    mov byte ptr [disk_drive], al
    ret

handle_ren:
    mov byte ptr [file_command_length], 3
    call fs_init_current
    cmp byte ptr [fs_ready], 1
    jne handle_fs_unavailable
    mov si, OFFSET FLAT:input_buf
    add si, 3
    call skip_spaces
    cmp byte ptr [si], 0
    je handle_two_path_usage
    mov byte ptr [path_mode], 0
    call path_resolve
    cmp byte ptr [path_error], 0
    jne handle_path_error
    mov word ptr [rename_dest_input_ptr], si
    mov al, byte ptr [path_target_drive]
    mov byte ptr [rename_source_drive], al
    mov ax, word ptr [path_result_parent]
    mov word ptr [rename_source_parent], ax
    mov word ptr [dir_search_cluster], ax
    call find_entry
    cmp byte ptr [dir_error], 0
    jne handle_disk_error
    cmp byte ptr [dir_corrupt], 0
    jne handle_file_corrupt
    cmp byte ptr [file_found], 1
    jne handle_file_not_found
    mov si, OFFSET FLAT:filename_buf
    mov di, OFFSET FLAT:rename_source_name
    mov cx, 11
    cld
    rep movsb

    mov si, word ptr [rename_dest_input_ptr]
handle_ren_check_destination_path:
    mov al, byte ptr [si]
    test al, al
    jz handle_ren_short_destination
    cmp al, ' '
    je handle_ren_short_destination
    cmp al, '/'
    je handle_ren_full_destination
    cmp al, 0x5C
    je handle_ren_full_destination
    cmp al, ':'
    je handle_ren_full_destination
    inc si
    jmp handle_ren_check_destination_path
handle_ren_short_destination:
    mov al, byte ptr [rename_source_drive]
    mov byte ptr [path_target_drive], al
    mov si, word ptr [rename_dest_input_ptr]
    call parse_filename
    cmp byte ptr [filename_valid], 1
    jne handle_bad_path
    mov ax, word ptr [rename_source_parent]
    mov word ptr [path_result_parent], ax
    jmp handle_ren_destination_ready
handle_ren_full_destination:
    mov si, word ptr [rename_dest_input_ptr]
    mov byte ptr [path_mode], 0
    call path_resolve
    mov al, byte ptr [path_target_drive]
    cmp al, byte ptr [rename_source_drive]
    jne handle_cross_drive_unsupported
    cmp byte ptr [path_error], 0
    jne handle_path_error
    mov ax, word ptr [path_result_parent]
    cmp ax, word ptr [rename_source_parent]
    jne handle_rename_different_directory
handle_ren_destination_ready:
    mov si, OFFSET FLAT:filename_buf
    mov di, OFFSET FLAT:rename_dest_name
    mov cx, 11
    rep movsb
    mov si, OFFSET FLAT:rename_source_name
    mov di, OFFSET FLAT:rename_dest_name
    mov cx, 11
    repe cmpsb
    je handle_ren_same_name

    mov ax, word ptr [rename_source_parent]
    mov word ptr [dir_search_cluster], ax
    mov si, OFFSET FLAT:rename_dest_name
    mov di, OFFSET FLAT:filename_buf
    mov cx, 11
    rep movsb
    call find_entry
    cmp byte ptr [dir_error], 0
    jne handle_disk_error
    cmp byte ptr [dir_corrupt], 0
    jne handle_file_corrupt
    cmp byte ptr [file_found], 1
    je handle_file_exists

    mov si, OFFSET FLAT:rename_source_name
    mov di, OFFSET FLAT:filename_buf
    mov cx, 11
    rep movsb
    call find_entry
    cmp byte ptr [dir_error], 0
    jne handle_disk_error
    cmp byte ptr [file_found], 1
    jne handle_file_not_found
    mov di, word ptr [file_entry_ptr]
    mov si, OFFSET FLAT:rename_dest_name
    mov cx, 11
    rep movsb
    call sync_entry_directory
    jc handle_disk_error
    mov si, OFFSET FLAT:file_renamed_prefix
    call puts
    mov si, OFFSET FLAT:rename_dest_name
    call print_fat_name
    call print_newline
    ret
handle_ren_same_name:
    mov si, OFFSET FLAT:rename_same_name_message
    call puts
    ret

handle_cross_drive_unsupported:
    mov si, OFFSET FLAT:cross_drive_unsupported_message
    call puts
    ret

handle_two_path_usage:
    mov si, OFFSET FLAT:two_path_usage
    call puts
    ret

# Load a DOS-style COM image into its own 64 KiB segment and transfer control.
# Dispatch has already parsed filename_buf and saved the optional command tail.
handle_com:
    # dispatch already selected and loaded the drive named by path_result.
    cmp byte ptr [fs_ready], 1
    jne handle_fs_unavailable
    mov ax, word ptr [path_result_parent]
    mov word ptr [dir_search_cluster], ax
    call find_entry
    cmp byte ptr [dir_error], 0
    jne handle_disk_error
    cmp byte ptr [dir_corrupt], 0
    jne handle_file_corrupt
    cmp byte ptr [file_found], 1
    jne handle_file_not_found

    mov di, word ptr [file_entry_ptr]
    test byte ptr [di + 11], 0x10
    jnz handle_is_directory
    mov ax, word ptr [di + 26]
    mov word ptr [file_cluster], ax
    mov word ptr [file_cluster_sector], 0
    mov ax, word ptr [di + 28]
    mov word ptr [file_remaining_low], ax
    mov ax, word ptr [di + 30]
    mov word ptr [file_remaining_high], ax
    cmp word ptr [file_remaining_high], 0
    jne handle_com_too_large
    cmp word ptr [file_remaining_low], 0
    je handle_com_empty
    cmp word ptr [file_remaining_low], COM_MAX_SIZE
    ja handle_com_too_large

    # Keep nested COM programs in separate 64 KiB segments so a parent (such
    # as DESKTOP.COM) remains resident while it launches a child program.
    movzx ax, byte ptr [program_depth]
    shl ax, 12
    add ax, COM_LOAD_SEGMENT
    mov word ptr [program_load_segment], ax

    # Zero the complete program segment, including PSP and initial stack.
    mov es, ax
    xor di, di
    xor ax, ax
    mov cx, 0x8000
    cld
    rep stosw

    mov di, COM_LOAD_OFFSET
    mov ax, word ptr [fs_cluster_count]
    mov word ptr [file_chain_steps], ax
handle_com_load_cluster:
    cmp word ptr [file_chain_steps], 0
    je handle_com_file_corrupt
    mov ax, word ptr [file_cluster]
    cmp ax, 2
    jb handle_com_file_corrupt
    cmp ax, word ptr [fs_max_cluster]
    ja handle_com_file_corrupt

    cmp word ptr [file_remaining_low], 512
    jae handle_com_full_sector
    mov ax, word ptr [file_remaining_low]
    mov word ptr [file_sector_bytes], ax
    jmp handle_com_read_sector
handle_com_full_sector:
    mov word ptr [file_sector_bytes], 512
handle_com_read_sector:
    mov ax, word ptr [file_cluster]
    call cluster_to_lba
    add ax, word ptr [file_cluster_sector]
    call disk_read_lba
    jc handle_com_disk_error

    mov si, OFFSET FLAT:io_buffer
    mov cx, word ptr [file_sector_bytes]
    rep movsb
    mov ax, word ptr [file_remaining_low]
    sub ax, word ptr [file_sector_bytes]
    mov word ptr [file_remaining_low], ax
    test ax, ax
    jz handle_com_loaded

    mov ax, word ptr [file_cluster_sector]
    inc ax
    cmp ax, word ptr [fs_sectors_per_cluster]
    jae handle_com_next_cluster
    mov word ptr [file_cluster_sector], ax
    jmp handle_com_load_cluster
handle_com_next_cluster:
    mov word ptr [file_cluster_sector], 0
    mov ax, word ptr [file_cluster]
    call fat_get
    cmp ax, FAT12_EOC_MIN
    jae handle_com_file_corrupt
    cmp ax, 2
    jb handle_com_file_corrupt
    cmp ax, word ptr [fs_max_cluster]
    ja handle_com_file_corrupt
    mov word ptr [file_cluster], ax
    dec word ptr [file_chain_steps]
    jmp handle_com_load_cluster

handle_com_loaded:
    # Minimal PSP: INT 20h termination stub, end segment, and command tail.
    mov ax, word ptr [program_load_segment]
    mov es, ax
    mov word ptr es:[0], 0x20CD
    add ax, 0x1000
    mov word ptr es:[2], ax
    mov si, word ptr [program_args_ptr]
    mov di, 0x0081
    xor cx, cx
    cmp byte ptr [si], 0
    je handle_com_copy_tail
    mov byte ptr es:[di], ' '
    inc di
    inc cx
handle_com_copy_tail:
    cmp byte ptr [si], 0
    je handle_com_tail_done
    cmp cx, 126
    jae handle_com_tail_done
    lodsb
    stosb
    inc cx
    jmp handle_com_copy_tail
handle_com_tail_done:
    mov byte ptr es:[0x0080], cl
    mov byte ptr es:[di], 0x0D
    mov word ptr es:[0xFFFE], 0

    # Restore the kernel's normal DS:ES=0000:0000 before saving its context.
    push ax
    mov ax, ds
    mov es, ax
    pop ax

    # Save the shell context and the existing DOS interrupt vectors.
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    push bp
    push ds
    push es
    pushf
    cli
    mov ax, ss
    mov word ptr [program_saved_ss], ax
    mov ax, sp
    mov word ptr [program_saved_sp], ax

    mov ax, word ptr [0x0080]
    mov word ptr [program_old_int20_offset], ax
    mov ax, word ptr [0x0082]
    mov word ptr [program_old_int20_segment], ax
    mov ax, word ptr [0x0084]
    mov word ptr [program_old_int21_offset], ax
    mov ax, word ptr [0x0086]
    mov word ptr [program_old_int21_segment], ax

    mov ax, OFFSET FLAT:program_exit_interrupt
    mov word ptr [0x0080], ax
    mov word ptr [0x0082], 0
    mov ax, OFFSET FLAT:program_int21
    mov word ptr [0x0084], ax
    mov word ptr [0x0086], 0

    cli
    mov ax, word ptr [program_load_segment]
    mov ss, ax
    mov sp, 0xFFFE
    push ax
    push COM_LOAD_OFFSET
    mov ds, ax
    mov es, ax
    xor ax, ax
    xor bx, bx
    xor cx, cx
    xor dx, dx
    xor si, si
    xor di, di
    xor bp, bp
    sti
    retf

handle_com_empty:
    mov si, OFFSET FLAT:program_empty_message
    call puts
    ret
handle_com_too_large:
    mov si, OFFSET FLAT:program_too_large_message
    call puts
    ret
handle_com_file_corrupt:
    xor ax, ax
    mov es, ax
    jmp handle_file_corrupt
handle_com_disk_error:
    xor ax, ax
    mov es, ax
    jmp handle_disk_error

# INT 20h and INT 21h/AH=4Ch terminate the COM program without returning to it.
program_exit_interrupt:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ax, word ptr [program_saved_ss]
    mov ss, ax
    mov sp, word ptr [program_saved_sp]
    jmp program_return

# Minimal DOS console API: INT 21h/AH=02h, AH=09h, and AH=4Ch.
program_int21:
    cmp ah, 0x4C
    je program_exit_interrupt
    cmp ah, 0x02
    je program_int21_char
    cmp ah, 0x09
    je program_int21_string
    cmp ah, 0xE0
    je program_int21_list
    cmp ah, 0xE1
    je program_int21_command
    iret

program_int21_char:
    push bx
    push cx
    push dx
    push si
    push di
    push bp
    push ds
    push es
    mov al, dl
    xor bx, bx
    mov ds, bx
    call putc
    pop es
    pop ds
    pop bp
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    iret

program_int21_string:
    push bx
    push cx
    push dx
    push si
    push di
    push bp
    push ds
    push es
    mov ax, ds
    mov es, ax
    xor ax, ax
    mov ds, ax
    mov si, dx
program_int21_string_loop:
    mov al, byte ptr es:[si]
    cmp al, '$'
    je program_int21_string_done
    inc si
    call putc
    jmp program_int21_string_loop
program_int21_string_done:
    mov al, '$'
    pop es
    pop ds
    pop bp
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    iret

# INT 21h/AH=E0: enumerate one 18-entry FAT12 directory window.
# DS:DX is an absolute path; ES:DI receives raw entries; CX is the start index.
# Returns AX=count, DX=total, and CF=error.
program_int21_list:
    push bp
    mov bp, sp
    push bx
    push cx
    push si
    push di
    push ds
    push es

    mov ax, ds
    xor bx, bx
    mov ds, bx
    mov word ptr [api_program_segment], ax
    mov ax, es
    mov word ptr [api_output_segment], ax
    mov word ptr [api_output_offset], di
    mov word ptr [api_path_offset], dx
    mov word ptr [api_start_index], cx
    mov word ptr [api_result_count], 0
    mov word ptr [api_result_total], 0
    mov byte ptr [api_error], 0

    mov ax, word ptr [api_program_segment]
    mov es, ax
    mov si, word ptr [api_path_offset]
    mov di, OFFSET FLAT:input_buf
    mov cx, 128
program_int21_list_copy_path:
    mov al, byte ptr es:[si]
    mov byte ptr [di], al
    inc si
    inc di
    test al, al
    jz program_int21_list_path_ready
    loop program_int21_list_copy_path
    mov byte ptr [api_error], 1
    jmp program_int21_list_finish

program_int21_list_path_ready:
    xor ax, ax
    mov es, ax
    mov byte ptr [path_mode], 1
    mov si, OFFSET FLAT:input_buf
    call path_resolve
    cmp byte ptr [path_error], 0
    jne program_int21_list_fail
    cmp byte ptr [fs_ready], 1
    jne program_int21_list_fail

    mov ax, word ptr [path_result_cluster]
    test ax, ax
    jnz program_int21_list_subdirectory
    mov di, OFFSET FLAT:root_buffer
    mov cx, FAT12_ROOT_ENTRIES
program_int21_list_root_loop:
    cmp byte ptr [di], 0
    je program_int21_list_finish
    cmp byte ptr [di], 0xE5
    je program_int21_list_root_next
    cmp byte ptr [di], '.'
    je program_int21_list_root_next
    test byte ptr [di + 11], 0x08
    jnz program_int21_list_root_next
    call program_int21_list_record
program_int21_list_root_next:
    add di, 32
    loop program_int21_list_root_loop
    jmp program_int21_list_finish

program_int21_list_subdirectory:
    cmp ax, 2
    jb program_int21_list_fail
    cmp ax, word ptr [fs_max_cluster]
    ja program_int21_list_fail
    mov word ptr [dir_scan_cluster], ax
    mov ax, word ptr [fs_cluster_count]
    mov word ptr [dir_scan_steps], ax
program_int21_list_load_cluster:
    mov ax, word ptr [dir_scan_cluster]
    call directory_load_cluster
    jc program_int21_list_fail
    mov di, OFFSET FLAT:dir_buffer
    mov cx, word ptr [fs_entries_per_cluster]
program_int21_list_sub_loop:
    cmp byte ptr [di], 0
    je program_int21_list_finish
    cmp byte ptr [di], 0xE5
    je program_int21_list_sub_next
    cmp byte ptr [di], '.'
    je program_int21_list_sub_next
    test byte ptr [di + 11], 0x08
    jnz program_int21_list_sub_next
    call program_int21_list_record
program_int21_list_sub_next:
    add di, 32
    loop program_int21_list_sub_loop
    mov ax, word ptr [dir_scan_cluster]
    call fat_get
    cmp ax, FAT12_EOC_MIN
    jae program_int21_list_finish
    cmp ax, 2
    jb program_int21_list_fail
    cmp ax, word ptr [fs_max_cluster]
    ja program_int21_list_fail
    mov word ptr [dir_scan_cluster], ax
    dec word ptr [dir_scan_steps]
    jnz program_int21_list_load_cluster
    jmp program_int21_list_fail

program_int21_list_record:
    push ax
    push cx
    mov ax, word ptr [api_result_total]
    cmp ax, word ptr [api_start_index]
    jb program_int21_list_record_count
    mov ax, word ptr [api_result_count]
    cmp ax, API_LIST_CAPACITY
    jae program_int21_list_record_count
    mov word ptr [api_entry_ptr], di
    mov bx, 32
    mul bx
    add ax, word ptr [api_output_offset]
    mov di, ax
    mov ax, word ptr [api_output_segment]
    mov es, ax
    mov si, word ptr [api_entry_ptr]
    mov cx, 32
    cld
    rep movsb
    mov di, word ptr [api_entry_ptr]
    inc word ptr [api_result_count]
program_int21_list_record_count:
    inc word ptr [api_result_total]
    pop cx
    pop ax
    ret

program_int21_list_fail:
    mov byte ptr [api_error], 1
program_int21_list_finish:
    cmp byte ptr [api_error], 0
    jne program_int21_list_set_carry
    and word ptr [bp + 6], 0xFFFE
    jmp program_int21_list_return
program_int21_list_set_carry:
    or word ptr [bp + 6], 1
program_int21_list_return:
    mov ax, word ptr [api_result_count]
    mov dx, word ptr [api_result_total]
    pop es
    pop ds
    pop di
    pop si
    pop cx
    pop bx
    pop bp
    iret

# INT 21h/AH=E1 runs a NUL-terminated MYSCREEN shell command at DS:DX.
program_int21_command:
    push bp
    mov bp, sp
    push bx
    push cx
    push dx
    push si
    push di
    push ds
    push es

    mov ax, ds
    xor bx, bx
    mov ds, bx
    mov word ptr [api_program_segment], ax
    mov word ptr [api_path_offset], dx
    mov byte ptr [api_error], 0
    mov ax, word ptr [api_program_segment]
    mov es, ax
    mov si, word ptr [api_path_offset]
    mov di, OFFSET FLAT:input_buf
    mov bx, OFFSET FLAT:input_raw_buf
    mov cx, 128
program_int21_command_copy:
    mov al, byte ptr es:[si]
    mov byte ptr [di], al
    mov byte ptr [bx], al
    inc si
    inc di
    inc bx
    test al, al
    jz program_int21_command_ready
    loop program_int21_command_copy
    mov byte ptr [api_error], 1
    jmp program_int21_command_finish
program_int21_command_ready:
    xor ax, ax
    mov es, ax
    mov byte ptr [input_len], 0
    call normalize_input
    call program_sync_cursor

    # Save the active COM's return context around a child dispatch. The loader
    # places each nested image in a different segment; these slots preserve the
    # parent's stack and INT vectors until the child returns.
    movzx bx, byte ptr [program_depth]
    cmp bx, MAX_PROGRAM_NESTING
    jae program_int21_command_nested_limit
    mov ax, bx
    shl bx, 3
    shl ax, 2
    add bx, ax
    mov ax, word ptr [program_saved_ss]
    mov word ptr [program_context_stack + bx], ax
    mov ax, word ptr [program_saved_sp]
    mov word ptr [program_context_stack + bx + 2], ax
    mov ax, word ptr [program_old_int20_offset]
    mov word ptr [program_context_stack + bx + 4], ax
    mov ax, word ptr [program_old_int20_segment]
    mov word ptr [program_context_stack + bx + 6], ax
    mov ax, word ptr [program_old_int21_offset]
    mov word ptr [program_context_stack + bx + 8], ax
    mov ax, word ptr [program_old_int21_segment]
    mov word ptr [program_context_stack + bx + 10], ax
    inc byte ptr [program_depth]
    call dispatch
    dec byte ptr [program_depth]

    movzx bx, byte ptr [program_depth]
    mov ax, bx
    shl bx, 3
    shl ax, 2
    add bx, ax
    mov ax, word ptr [program_context_stack + bx]
    mov word ptr [program_saved_ss], ax
    mov ax, word ptr [program_context_stack + bx + 2]
    mov word ptr [program_saved_sp], ax
    mov ax, word ptr [program_context_stack + bx + 4]
    mov word ptr [program_old_int20_offset], ax
    mov ax, word ptr [program_context_stack + bx + 6]
    mov word ptr [program_old_int20_segment], ax
    mov ax, word ptr [program_context_stack + bx + 8]
    mov word ptr [program_old_int21_offset], ax
    mov ax, word ptr [program_context_stack + bx + 10]
    mov word ptr [program_old_int21_segment], ax
    jmp program_int21_command_finish
program_int21_command_nested_limit:
    mov byte ptr [api_error], 1
program_int21_command_finish:
    cmp byte ptr [api_error], 0
    jne program_int21_command_set_carry
    and word ptr [bp + 6], 0xFFFE
    jmp program_int21_command_return
program_int21_command_set_carry:
    or word ptr [bp + 6], 1
program_int21_command_return:
    pop es
    pop ds
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop bp
    xor ax, ax
    iret

program_sync_cursor:
    push ax
    push bx
    push dx
    mov ah, 0x03
    xor bx, bx
    int 0x10
    xor ax, ax
    mov al, dh
    mov bx, 80
    mul bx
    xor bx, bx
    mov bl, dl
    add ax, bx
    mov word ptr [cursor_pos], ax
    pop dx
    pop bx
    pop ax
    ret

program_return:
    mov ax, word ptr [program_old_int20_offset]
    mov word ptr [0x0080], ax
    mov ax, word ptr [program_old_int20_segment]
    mov word ptr [0x0082], ax
    mov ax, word ptr [program_old_int21_offset]
    mov word ptr [0x0084], ax
    mov ax, word ptr [program_old_int21_segment]
    mov word ptr [0x0086], ax

    # Reconcile the shell's cursor with BIOS programs that used INT 10h.
    mov ah, 0x03
    xor bx, bx
    int 0x10
    xor ax, ax
    mov al, dh
    mov bx, 80
    mul bx
    xor bx, bx
    mov bl, dl
    add ax, bx
    mov word ptr [cursor_pos], ax
    call print_newline

    popf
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
