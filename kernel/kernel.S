.intel_syntax noprefix
.code16
.include "kernel/version.inc"
.section .text
.global _start

_start:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x7000
    mov byte ptr [disk_drive], dl
    mov byte ptr [boot_bios_drive], dl
    cmp dl, 0x80
    jb boot_drive_is_floppy
    mov byte ptr [current_drive], 1
    jmp boot_drive_selected
boot_drive_is_floppy:
    mov byte ptr [current_drive], 0
boot_drive_selected:
    cld
    sti

    # BIOS VGA mode 03h: 80 columns x 25 rows, color text.
    mov ax, 0x0003
    int 0x10
    mov byte ptr [text_color], 0x07
    call fs_init
    call clear_screen
    call draw_welcome
    call maybe_autostart_setup
    call maybe_autostart_desktop

shell_loop:
    # Keep the prompt cyan while preserving the user's selected text color.
    mov al, byte ptr [text_color]
    mov byte ptr [saved_color], al
    mov byte ptr [text_color], 0x0B
    call print_cwd_path
    mov al, '>'
    call putc
    mov al, ' '
    call putc
    mov al, byte ptr [saved_color]
    mov byte ptr [text_color], al

    call read_line
    call normalize_input
    cmp byte ptr [input_buf], 0
    je shell_loop
    call dispatch
    jmp shell_loop

# Print a first-boot screen using a few VGA text attributes.
draw_welcome:
    mov byte ptr [text_color], 0x0B
    mov si, OFFSET FLAT:welcome_top
    call puts
    mov byte ptr [text_color], 0x0F
    mov si, OFFSET FLAT:welcome_title
    call puts
    mov byte ptr [text_color], 0x0E
    mov si, OFFSET FLAT:welcome_subtitle
    call puts
    mov byte ptr [text_color], 0x0B
    mov si, OFFSET FLAT:welcome_bottom
    call puts
    mov byte ptr [text_color], 0x07
    mov si, OFFSET FLAT:welcome_line1
    call puts
    mov si, OFFSET FLAT:welcome_line2
    call puts
    cmp byte ptr [fs_ready], 1
    jne welcome_fs_unavailable
    mov si, OFFSET FLAT:welcome_fs_ready
    call puts
    jmp welcome_fs_status_done
welcome_fs_unavailable:
    mov si, OFFSET FLAT:welcome_fs_unavailable_message
    call puts
welcome_fs_status_done:
    mov si, OFFSET FLAT:welcome_line3
    call puts
    mov si, OFFSET FLAT:welcome_line4
    call puts
    mov si, OFFSET FLAT:welcome_blank
    call puts
    ret

# Installer floppies start SETUP.COM automatically after booting.
maybe_autostart_setup:
    cmp byte ptr [boot_bios_drive], 0
    jne maybe_autostart_done
    cmp byte ptr [fs_ready], 1
    jne maybe_autostart_done
    mov si, OFFSET FLAT:setup_com_name
    mov di, OFFSET FLAT:filename_buf
    mov cx, 11
    cld
    rep movsb
    mov word ptr [dir_search_cluster], 0
    call find_entry
    cmp byte ptr [file_found], 1
    jne maybe_autostart_done
    mov byte ptr [setup_autostarted], 1
    mov word ptr [path_result_parent], 0
    mov word ptr [program_args_ptr], OFFSET FLAT:empty_program_args
    mov si, OFFSET FLAT:setup_autostart_message
    call puts
    call handle_com
maybe_autostart_done:
    ret

# Start the graphical Program Manager when DESKTOP.COM is present. Installer
# media deliberately return to the text shell after SETUP.COM completes.
maybe_autostart_desktop:
    cmp byte ptr [setup_autostarted], 1
    je maybe_autostart_desktop_done
    cmp byte ptr [fs_ready], 1
    jne maybe_autostart_desktop_done
    mov si, OFFSET FLAT:desktop_com_name
    mov di, OFFSET FLAT:filename_buf
    mov cx, 11
    cld
    rep movsb
    mov word ptr [dir_search_cluster], 0
    call find_entry
    cmp byte ptr [file_found], 1
    jne maybe_autostart_desktop_done
    mov di, word ptr [file_entry_ptr]
    test byte ptr [di + 11], 0x10
    jnz maybe_autostart_desktop_done
    mov word ptr [path_result_parent], 0
    mov word ptr [program_args_ptr], OFFSET FLAT:empty_program_args
    call handle_com
maybe_autostart_desktop_done:
    ret

# Print a zero-terminated string at DS:SI. Preserves AX and SI.
puts:
    push ax
    push si
puts_loop:
    lodsb
    test al, al
    jz puts_done
    call putc
    jmp puts_loop
puts_done:
    pop si
    pop ax
    ret

# Write one character into VGA text memory. AL is the character;
# CR, LF, and backspace are handled here as well.
putc:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    push bp
    push es

    cmp al, 0x0D
    je putc_cr
    cmp al, 0x0A
    je putc_lf
    cmp al, 0x08
    je putc_backspace

    cmp word ptr [cursor_pos], 2000
    jb putc_write
    call scroll_screen
putc_write:
    mov bx, 0xB800
    mov es, bx
    mov di, word ptr [cursor_pos]
    shl di, 1
    mov ah, byte ptr [text_color]
    mov word ptr es:[di], ax
    inc word ptr [cursor_pos]
    cmp word ptr [cursor_pos], 2000
    jb putc_done
    call scroll_screen
    jmp putc_done

putc_cr:
    mov ax, word ptr [cursor_pos]
    xor dx, dx
    mov bx, 80
    div bx
    mov bx, 80
    mul bx
    mov word ptr [cursor_pos], ax
    jmp putc_done

putc_lf:
    mov ax, word ptr [cursor_pos]
    xor dx, dx
    mov bx, 80
    div bx
    inc ax
    mov bx, 80
    mul bx
    mov word ptr [cursor_pos], ax
    cmp ax, 2000
    jb putc_done
    call scroll_screen
    jmp putc_done

putc_backspace:
    cmp word ptr [cursor_pos], 0
    je putc_done
    dec word ptr [cursor_pos]
    mov bx, 0xB800
    mov es, bx
    mov di, word ptr [cursor_pos]
    shl di, 1
    mov al, ' '
    mov ah, byte ptr [text_color]
    mov word ptr es:[di], ax

putc_done:
    call sync_cursor
    pop es
    pop bp
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

# Scroll VGA text memory up one row, keeping the last row blank.
scroll_screen:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    push bp
    push ds
    push es

    mov al, byte ptr [text_color]
    mov ah, al
    mov al, ' '
    push ax

    mov ax, 0xB800
    mov ds, ax
    mov es, ax
    mov si, 160
    xor di, di
    mov cx, 1920
    cld
    rep movsw

    pop ax
    mov di, 3840
    mov cx, 80
    rep stosw

    pop es
    pop ds
    mov word ptr [cursor_pos], 1920

    pop bp
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

# Keep the hardware cursor in sync with the VGA buffer cursor.
sync_cursor:
    push ax
    push bx
    push dx
    mov ax, word ptr [cursor_pos]
    xor dx, dx
    mov bx, 80
    div bx
    mov dh, al
    mov ah, 0x02
    mov bh, 0
    int 0x10
    pop dx
    pop bx
    pop ax
    ret

clear_screen:
    push ax
    push bx
    push cx
    push di
    push es
    mov bx, 0xB800
    mov es, bx
    xor di, di
    mov al, ' '
    mov ah, byte ptr [text_color]
    mov cx, 2000
    cld
    rep stosw
    mov word ptr [cursor_pos], 0
    pop es
    pop di
    pop cx
    pop bx
    pop ax
    call sync_cursor
    ret

print_newline:
    mov al, 0x0D
    call putc
    mov al, 0x0A
    call putc
    ret

# Read one editable line from the BIOS keyboard into input_buf.
read_line:
    mov byte ptr [input_len], 0
    mov byte ptr [input_buf], 0
    mov byte ptr [input_raw_buf], 0
read_key:
    xor ax, ax
    int 0x16
    cmp al, 0x0D
    je read_enter
    cmp al, 0x08
    je read_backspace
    cmp al, 0x1B
    je read_escape
    cmp al, 0x20
    jb read_key
    cmp al, 0x7E
    ja read_key
    cmp byte ptr [input_len], 127
    jae read_key

    mov bl, byte ptr [input_len]
    xor bh, bh
    mov di, OFFSET FLAT:input_buf
    add di, bx
    mov byte ptr [di], al
    inc di
    mov byte ptr [di], 0
    mov di, OFFSET FLAT:input_raw_buf
    add di, bx
    mov byte ptr [di], al
    inc di
    mov byte ptr [di], 0
    inc byte ptr [input_len]
    call putc
    jmp read_key

read_backspace:
    cmp byte ptr [input_len], 0
    je read_key
    dec byte ptr [input_len]
    mov bl, byte ptr [input_len]
    xor bh, bh
    mov di, OFFSET FLAT:input_buf
    add di, bx
    mov byte ptr [di], 0
    mov di, OFFSET FLAT:input_raw_buf
    add di, bx
    mov byte ptr [di], 0
    mov al, 0x08
    call putc
    jmp read_key

read_escape:
    # Escape clears the current input line without touching the prompt.
    cmp byte ptr [input_len], 0
    je read_key
    dec byte ptr [input_len]
    mov bl, byte ptr [input_len]
    xor bh, bh
    mov di, OFFSET FLAT:input_buf
    add di, bx
    mov byte ptr [di], 0
    mov di, OFFSET FLAT:input_raw_buf
    add di, bx
    mov byte ptr [di], 0
    mov al, 0x08
    call putc
    jmp read_escape

read_enter:
    call print_newline
    ret

# Trim surrounding spaces and uppercase ASCII for case-insensitive commands.
normalize_input:
    push ax
    push si
    push di
    mov si, OFFSET FLAT:input_buf
normalize_skip_leading:
    cmp byte ptr [si], 0
    je normalize_copy_start
    cmp byte ptr [si], ' '
    jne normalize_copy_start
    inc si
    jmp normalize_skip_leading

normalize_copy_start:
    mov di, OFFSET FLAT:input_buf
    cmp si, di
    je normalize_find_end
normalize_copy:
    lodsb
    stosb
    test al, al
    jnz normalize_copy

normalize_find_end:
    mov di, OFFSET FLAT:input_buf
normalize_find_null:
    cmp byte ptr [di], 0
    je normalize_trim
    inc di
    jmp normalize_find_null
normalize_trim:
    dec di
    cmp di, OFFSET FLAT:input_buf
    jb normalize_uppercase
    cmp byte ptr [di], ' '
    jne normalize_uppercase
    mov byte ptr [di], 0
    jmp normalize_trim

normalize_uppercase:
    mov si, OFFSET FLAT:input_buf
normalize_uppercase_loop:
    mov al, byte ptr [si]
    test al, al
    jz normalize_done
    cmp al, 'a'
    jb normalize_uppercase_next
    cmp al, 'z'
    ja normalize_uppercase_next
    sub al, 32
    mov byte ptr [si], al
normalize_uppercase_next:
    inc si
    jmp normalize_uppercase_loop
normalize_done:
    pop di
    pop si
    pop ax
    ret

# Compare zero-terminated strings DS:SI and DS:DI. Returns AL=1 when equal.
string_equals:
    push bx
string_equals_loop:
    mov al, byte ptr [si]
    mov bl, byte ptr [di]
    cmp al, bl
    jne string_equals_no
    test al, al
    jz string_equals_yes
    inc si
    inc di
    jmp string_equals_loop
string_equals_yes:
    mov al, 1
    jmp string_equals_done
string_equals_no:
    xor al, al
string_equals_done:
    pop bx
    ret

# Check whether DS:SI starts with the zero-terminated prefix DS:DI.
starts_with:
    push bx
starts_with_loop:
    mov bl, byte ptr [di]
    test bl, bl
    jz starts_with_yes
    cmp byte ptr [si], bl
    jne starts_with_no
    inc si
    inc di
    jmp starts_with_loop
starts_with_yes:
    mov al, 1
    jmp starts_with_done
starts_with_no:
    xor al, al
starts_with_done:
    pop bx
    ret

dispatch:
    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:kw_help
    call string_equals
    test al, al
    jnz handle_help

    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:kw_about
    call string_equals
    test al, al
    jnz handle_about

    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:kw_ver
    call string_equals
    test al, al
    jnz handle_ver

    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:kw_info
    call string_equals
    test al, al
    jnz handle_info

    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:kw_time
    call string_equals
    test al, al
    jnz handle_time

    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:kw_clear
    call string_equals
    test al, al
    jnz handle_clear

    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:kw_cls
    call string_equals
    test al, al
    jnz handle_clear

    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:kw_reboot
    call string_equals
    test al, al
    jnz handle_reboot

    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:kw_halt
    call string_equals
    test al, al
    jnz handle_halt

    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:kw_drive_a
    call string_equals
    test al, al
    jnz handle_drive_a

    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:kw_drive_c
    call string_equals
    test al, al
    jnz handle_drive_c

    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:kw_install
    call string_equals
    test al, al
    jnz handle_install_usage
    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:prefix_install
    call starts_with
    test al, al
    jnz handle_install

    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:kw_setup
    call string_equals
    test al, al
    jnz handle_setup

    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:kw_vc
    call string_equals
    test al, al
    jnz handle_vc

    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:kw_dir
    call string_equals
    test al, al
    jnz handle_dir

    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:kw_ls
    call string_equals
    test al, al
    jnz handle_dir
    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:prefix_dir
    call starts_with
    test al, al
    jnz handle_dir
    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:prefix_ls
    call starts_with
    test al, al
    jnz handle_dir

    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:kw_type
    call string_equals
    test al, al
    jnz handle_file_usage
    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:prefix_type
    call starts_with
    test al, al
    jnz handle_type

    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:kw_cat
    call string_equals
    test al, al
    jnz handle_file_usage
    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:prefix_cat
    call starts_with
    test al, al
    jnz handle_cat

    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:kw_write
    call string_equals
    test al, al
    jnz handle_file_usage
    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:prefix_write
    call starts_with
    test al, al
    jnz handle_write

    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:kw_del
    call string_equals
    test al, al
    jnz handle_file_usage
    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:prefix_del
    call starts_with
    test al, al
    jnz handle_delete

    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:kw_cd
    call string_equals
    test al, al
    jnz handle_cd
    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:prefix_cd
    call starts_with
    test al, al
    jnz handle_cd

    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:kw_md
    call string_equals
    test al, al
    jnz handle_directory_usage
    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:prefix_md
    call starts_with
    test al, al
    jnz handle_mkdir_md
    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:kw_mkdir
    call string_equals
    test al, al
    jnz handle_directory_usage
    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:prefix_mkdir
    call starts_with
    test al, al
    jnz handle_mkdir_mkdir

    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:kw_rd
    call string_equals
    test al, al
    jnz handle_directory_usage
    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:prefix_rd
    call starts_with
    test al, al
    jnz handle_rmdir_rd
    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:kw_rmdir
    call string_equals
    test al, al
    jnz handle_directory_usage
    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:prefix_rmdir
    call starts_with
    test al, al
    jnz handle_rmdir_rmdir

    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:kw_copy
    call string_equals
    test al, al
    jnz handle_two_path_usage
    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:prefix_copy
    call starts_with
    test al, al
    jnz handle_copy

    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:kw_ren
    call string_equals
    test al, al
    jnz handle_two_path_usage
    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:prefix_ren
    call starts_with
    test al, al
    jnz handle_ren

    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:kw_echo
    call string_equals
    test al, al
    jnz handle_echo_empty

    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:prefix_echo
    call starts_with
    test al, al
    jnz handle_echo

    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:kw_color
    call string_equals
    test al, al
    jnz handle_color_usage

    mov si, OFFSET FLAT:input_buf
    mov di, OFFSET FLAT:prefix_color
    call starts_with
    test al, al
    jnz handle_color

    # A path to a valid 8.3 .COM file can be entered directly at the prompt.
    call fs_init_current
    cmp byte ptr [fs_ready], 1
    jne dispatch_unknown
    mov si, OFFSET FLAT:input_raw_buf
    call skip_spaces
    mov byte ptr [path_mode], 0
    call path_resolve
    cmp byte ptr [path_error], 0
    jne dispatch_unknown
    cmp byte ptr [filename_buf + 8], 'C'
    jne dispatch_unknown
    cmp byte ptr [filename_buf + 9], 'O'
    jne dispatch_unknown
    cmp byte ptr [filename_buf + 10], 'M'
    jne dispatch_unknown
    mov word ptr [program_args_ptr], si
    jmp handle_com

dispatch_unknown:
    mov si, OFFSET FLAT:unknown_command
    call puts
    ret

handle_help:
    mov si, OFFSET FLAT:help_title
    call puts
    mov si, OFFSET FLAT:help_line1
    call puts
    mov si, OFFSET FLAT:help_line2
    call puts
    mov si, OFFSET FLAT:help_line3
    call puts
    mov si, OFFSET FLAT:help_line4
    call puts
    mov si, OFFSET FLAT:help_line5
    call puts
    mov si, OFFSET FLAT:help_line6
    call puts
    mov si, OFFSET FLAT:help_line7
    call puts
    mov si, OFFSET FLAT:help_line8
    call puts
    mov si, OFFSET FLAT:help_line9
    call puts
    mov si, OFFSET FLAT:help_line10
    call puts
    mov si, OFFSET FLAT:help_line11
    call puts
    mov si, OFFSET FLAT:help_line12
    call puts
    mov si, OFFSET FLAT:help_line13
    call puts
    mov si, OFFSET FLAT:help_line14
    call puts
    ret

handle_about:
    mov si, OFFSET FLAT:about_line1
    call puts
    mov si, OFFSET FLAT:about_line2
    call puts
    mov si, OFFSET FLAT:about_line3
    call puts
    ret

handle_ver:
    mov si, OFFSET FLAT:version_prefix
    call puts
    call print_version
    mov si, OFFSET FLAT:version_suffix
    call puts
    ret

print_version:
    mov al, MYSCREEN_VERSION_MAJOR
    call print_u8
    mov al, '.'
    call putc
    mov al, MYSCREEN_VERSION_MINOR
    call print_u8
    mov al, '.'
    call putc
    mov al, MYSCREEN_VERSION_PATCH
    call print_u8
    ret

# Print the unsigned byte in AL as decimal without leading zeroes.
print_u8:
    push ax
    push bx
    push cx
    push dx
    xor ah, ah
    xor cx, cx
    mov bx, 10
print_u8_divide:
    xor dx, dx
    div bx
    push dx
    inc cx
    test ax, ax
    jnz print_u8_divide
print_u8_emit:
    pop dx
    mov al, dl
    add al, '0'
    call putc
    loop print_u8_emit
    pop dx
    pop cx
    pop bx
    pop ax
    ret

handle_info:
    mov si, OFFSET FLAT:info_prefix
    call puts
    call print_version
    call print_newline
    mov si, OFFSET FLAT:info_line2
    call puts
    mov si, OFFSET FLAT:info_line3
    call puts
    mov si, OFFSET FLAT:info_line4
    call puts
    cmp byte ptr [fs_ready], 1
    jne info_fs_unavailable
    mov si, OFFSET FLAT:info_fs_ready
    call puts
    ret
info_fs_unavailable:
    mov si, OFFSET FLAT:info_fs_unavailable_message
    call puts
    ret

handle_time:
    mov ah, 0x02
    int 0x1A
    jc handle_time_error

    # BIOS RTC returns the clock as packed BCD in CH (hour), CL (minute),
    # and DH (second). Convert each pair into printable ASCII.
    push es
    xor ax, ax
    mov es, ax
    mov di, OFFSET FLAT:time_buf
    mov al, ch
    call bcd_to_chars
    mov al, ':'
    stosb
    mov al, cl
    call bcd_to_chars
    mov al, ':'
    stosb
    mov al, dh
    call bcd_to_chars
    xor al, al
    stosb
    pop es

    mov si, OFFSET FLAT:time_label
    call puts
    mov si, OFFSET FLAT:time_buf
    call puts
    call print_newline
    ret

handle_time_error:
    mov si, OFFSET FLAT:time_error
    call puts
    ret

# Input AL is packed BCD; append its two decimal digits at ES:DI.
bcd_to_chars:
    push bx
    mov bl, al
    mov al, bl
    shr al, 4
    and al, 0x0F
    add al, '0'
    stosb
    mov al, bl
    and al, 0x0F
    add al, '0'
    stosb
    pop bx
    ret

handle_clear:
    call clear_screen
    ret

handle_echo_empty:
    call print_newline
    ret

handle_echo:
    # Use the untouched input copy so ECHO preserves the user's letter case.
    mov si, OFFSET FLAT:input_raw_buf
handle_echo_skip_leading:
    cmp byte ptr [si], ' '
    jne handle_echo_start
    inc si
    jmp handle_echo_skip_leading
handle_echo_start:
    add si, 5
    call puts
    call print_newline
    ret

handle_color_usage:
    mov si, OFFSET FLAT:color_usage
    call puts
    ret

handle_color:
    mov si, OFFSET FLAT:input_buf
    add si, 6
    mov di, OFFSET FLAT:kw_cyan
    call string_equals
    test al, al
    jnz color_set_cyan

    mov si, OFFSET FLAT:input_buf
    add si, 6
    mov di, OFFSET FLAT:kw_green
    call string_equals
    test al, al
    jnz color_set_green

    mov si, OFFSET FLAT:input_buf
    add si, 6
    mov di, OFFSET FLAT:kw_amber
    call string_equals
    test al, al
    jnz color_set_amber

    mov si, OFFSET FLAT:input_buf
    add si, 6
    mov di, OFFSET FLAT:kw_white
    call string_equals
    test al, al
    jnz color_set_white

    mov si, OFFSET FLAT:input_buf
    add si, 6
    mov di, OFFSET FLAT:kw_red
    call string_equals
    test al, al
    jnz color_set_red

    jmp handle_color_usage

color_set_cyan:
    mov byte ptr [text_color], 0x0B
    jmp color_changed
color_set_green:
    mov byte ptr [text_color], 0x0A
    jmp color_changed
color_set_amber:
    mov byte ptr [text_color], 0x0E
    jmp color_changed
color_set_white:
    mov byte ptr [text_color], 0x0F
    jmp color_changed
color_set_red:
    mov byte ptr [text_color], 0x0C
color_changed:
    mov si, OFFSET FLAT:color_changed_message
    call puts
    ret

handle_reboot:
    mov si, OFFSET FLAT:reboot_message
    call puts
    int 0x19
    jmp handle_reboot

handle_halt:
    mov si, OFFSET FLAT:halt_message
    call puts
    cli
halt_loop:
    hlt
    jmp halt_loop

handle_setup:
    call fs_init_current
    cmp byte ptr [fs_ready], 1
    jne handle_fs_unavailable
    mov si, OFFSET FLAT:setup_com_name
    mov di, OFFSET FLAT:filename_buf
    mov cx, 11
    cld
    rep movsb
    mov word ptr [dir_search_cluster], 0
    call find_entry
    cmp byte ptr [file_found], 1
    jne handle_setup_missing
    mov word ptr [path_result_parent], 0
    mov word ptr [program_args_ptr], OFFSET FLAT:empty_program_args
    jmp handle_com
handle_setup_missing:
    mov si, OFFSET FLAT:setup_usage_message
    call puts
    ret

handle_vc:
    call fs_init_current
    cmp byte ptr [fs_ready], 1
    jne handle_fs_unavailable
    mov si, OFFSET FLAT:vc_com_name
    mov di, OFFSET FLAT:filename_buf
    mov cx, 11
    cld
    rep movsb
    mov word ptr [dir_search_cluster], 0
    call find_entry
    cmp byte ptr [file_found], 1
    jne handle_vc_missing
    mov di, word ptr [file_entry_ptr]
    test byte ptr [di + 11], 0x10
    jnz handle_vc_missing
    mov word ptr [path_result_parent], 0
    mov word ptr [program_args_ptr], OFFSET FLAT:empty_program_args
    jmp handle_com
handle_vc_missing:
    mov si, OFFSET FLAT:vc_missing_message
    call puts
    ret

.include "kernel/fs.inc"

.section .rodata
prompt:
    .asciz "myscreen> "
welcome_top:
    .asciz "+------------------------------------------------------------------------+\r\n"
welcome_title:
    .asciz "|                              MYSCREEN OS                               |\r\n"
welcome_subtitle:
    .asciz "|                    A tiny 16-bit x86 operating system                  |\r\n"
welcome_bottom:
    .asciz "+------------------------------------------------------------------------+\r\n"
welcome_line1:
    .asciz "  BIOS bootloader + assembly kernel. No host OS required.\r\n"
welcome_line2:
    .asciz "  VGA 80x25 shell; 320x200 Program Manager starts next.\r\n"
welcome_line3:
    .asciz "  FAT12 A:/C: files; type VC for the dual-panel manager.\r\n"
welcome_fs_ready:
    .asciz "  FAT12 boot volume mounted (read/write).\r\n"
welcome_fs_unavailable_message:
    .asciz "  FAT12 volume unavailable; file commands disabled.\r\n"
welcome_line4:
    .asciz "  Installer floppies launch Setup automatically; type SETUP to rerun.\r\n"
welcome_blank:
    .asciz "\r\n"
setup_com_name:
    .ascii "SETUP   COM"
vc_com_name:
    .ascii "VC      COM"
desktop_com_name:
    .ascii "DESKTOP COM"
empty_program_args:
    .asciz ""
setup_autostart_message:
    .asciz "Starting MYSCREEN Setup from installation media...\r\n"

kw_help:   .asciz "HELP"
kw_about:  .asciz "ABOUT"
kw_ver:    .asciz "VER"
kw_info:   .asciz "INFO"
kw_time:   .asciz "TIME"
kw_clear:  .asciz "CLEAR"
kw_cls:    .asciz "CLS"
kw_reboot: .asciz "REBOOT"
kw_halt:   .asciz "HALT"
kw_drive_a: .asciz "A:"
kw_drive_c: .asciz "C:"
kw_install: .asciz "INSTALL"
kw_setup:  .asciz "SETUP"
kw_vc:     .asciz "VC"
kw_dir:    .asciz "DIR"
kw_ls:     .asciz "LS"
kw_type:   .asciz "TYPE"
kw_cat:    .asciz "CAT"
kw_write:  .asciz "WRITE"
kw_del:    .asciz "DEL"
kw_cd:     .asciz "CD"
kw_md:     .asciz "MD"
kw_mkdir:  .asciz "MKDIR"
kw_rd:     .asciz "RD"
kw_rmdir:  .asciz "RMDIR"
kw_copy:   .asciz "COPY"
kw_ren:    .asciz "REN"
kw_echo:   .asciz "ECHO"
kw_color:  .asciz "COLOR"
prefix_type:  .asciz "TYPE "
prefix_cat:   .asciz "CAT "
prefix_write: .asciz "WRITE "
prefix_del:   .asciz "DEL "
prefix_dir:   .asciz "DIR "
prefix_ls:    .asciz "LS "
prefix_cd:    .asciz "CD "
prefix_md:    .asciz "MD "
prefix_mkdir: .asciz "MKDIR "
prefix_rd:    .asciz "RD "
prefix_rmdir: .asciz "RMDIR "
prefix_copy:  .asciz "COPY "
prefix_ren:   .asciz "REN "
prefix_echo:  .asciz "ECHO "
prefix_color: .asciz "COLOR "
prefix_install: .asciz "INSTALL "
kw_cyan:   .asciz "CYAN"
kw_green:  .asciz "GREEN"
kw_amber:  .asciz "AMBER"
kw_white:  .asciz "WHITE"
kw_red:    .asciz "RED"

help_title:
    .asciz "Available commands:\r\n"
help_line1:
    .asciz "  A:/C: drive; CD [path] changes the current directory/drive.\r\n"
help_line2:
    .asciz "  MD path / RD path Create or remove an empty directory.\r\n"
help_line3:
    .asciz "  DIR [path] / LS   List the current or named directory.\r\n"
help_line4:
    .asciz "  TYPE / CAT path   Print a text file.\r\n"
help_line5:
    .asciz "  DEL path          Delete a file.\r\n"
help_line6:
    .asciz "  COPY src dst      Copy across A:/C:; dst may be a directory.\r\n"
help_line7:
    .asciz "  REN old new       Rename within the same directory.\r\n"
help_line8:
    .asciz "  WRITE path text   Save or replace a text file.\r\n"
help_line9:
    .asciz "  NAME.COM          Run a 16-bit COM program from either drive.\r\n"
help_line10:
    .asciz "  SETUP from disks; INSTALL C: updates boot/kernel and preserves files.\r\n"
help_line11:
    .asciz "  VER, INFO, ABOUT  About this OS and its build.\r\n"
help_line12:
    .asciz "  TIME              Read the BIOS real-time clock.\r\n"
help_line13:
    .asciz "  ECHO / COLOR; VC opens the dual-panel file manager.\r\n"
help_line14:
    .asciz "  CLEAR/CLS, REBOOT, HALT. Paths use FAT12 8.3 names.\r\n"
about_line1:
    .asciz "MYSCREEN is a small, bootable x86 operating system written in assembly.\r\n"
about_line2:
    .asciz "It boots through the PC BIOS and runs its kernel in 16-bit real mode.\r\n"
about_line3:
    .asciz "FAT12 files and the dual-panel Commander are included; DOS-style COM is limited.\r\n"
version_prefix:
    .asciz "MYSCREEN OS version "
version_suffix:
    .asciz " (dual-panel Commander, FAT12, 16-bit real-mode kernel)\r\n"
info_prefix:
    .asciz "System: MYSCREEN OS "
info_line2:
    .asciz "CPU mode: 16-bit x86 real mode (BIOS services).\r\n"
info_line3:
    .asciz "Display: VGA text 80x25 with the colored Commander interface.\r\n"
info_line4:
    .asciz "Input: BIOS keyboard; clock: BIOS real-time clock.\r\n"
info_fs_ready:
    .asciz "Filesystem: FAT12 A: floppy and C: hard disk support enabled.\r\n"
info_fs_unavailable_message:
    .asciz "Filesystem: selected FAT12 volume is unavailable.\r\n"
dir_heading:
    .asciz "Directory of "
dir_entry_suffix:
    .asciz "  <DIR>"
dir_empty:
    .asciz "  (empty)\r\n"
current_directory_prefix:
    .asciz "Current directory: "
directory_created_prefix:
    .asciz "Created directory: "
directory_removed_prefix:
    .asciz "Removed directory: "
directory_usage:
    .asciz "Use CD [path], MD path, or RD path. Paths use FAT12 8.3 names.\r\n"
two_path_usage:
    .asciz "Use COPY source destination or REN oldname newname.\r\n"
file_usage:
    .asciz "Use DIR [path], TYPE/CAT path, WRITE path text, or DEL path.\r\n"
program_empty_message:
    .asciz "COM program is empty.\r\n"
program_too_large_message:
    .asciz "COM program exceeds MYSCREEN's 60 KiB limit.\r\n"
fs_unavailable_message:
    .asciz "Selected FAT12 filesystem is unavailable.\r\n"
bad_filename_message:
    .asciz "Use a valid 8.3 name, for example NOTE.TXT.\r\n"
bad_path_message:
    .asciz "Invalid path. Use A:\\ or C:\\, separators, and 8.3 names.\r\n"
path_not_found_message:
    .asciz "Path not found or not a directory.\r\n"
file_not_found_message:
    .asciz "File not found.\r\n"
file_exists_message:
    .asciz "A file or directory with that name already exists.\r\n"
not_a_file_message:
    .asciz "The path names a directory, not a file.\r\n"
not_a_directory_message:
    .asciz "The path does not name a directory.\r\n"
directory_not_empty_message:
    .asciz "Directory is not empty.\r\n"
directory_current_message:
    .asciz "Cannot remove the current directory or one of its parents.\r\n"
rename_same_directory_message:
    .asciz "REN can only rename within the same directory.\r\n"
cross_drive_unsupported_message:
    .asciz "Cross-drive REN is not supported; no changes made.\r\n"
setup_usage_message:
    .asciz "SETUP.COM is not on this disk. Boot the MYSCREEN installer floppy.\r\n"
vc_missing_message:
    .asciz "VC.COM is not on the current drive.\r\n"
install_usage_message:
    .asciz "Usage: INSTALL C: (target must be a prepared 4 MiB FAT12 volume).\r\n"
install_bad_volume_message:
    .asciz "C: is unavailable or does not have the required FAT12 layout.\r\n"
install_success_message:
    .asciz "Installed MYSCREEN boot code and kernel on C:; BPB and files preserved.\r\n"
copy_same_file_message:
    .asciz "Source and destination are the same file; nothing copied.\r\n"
rename_same_name_message:
    .asciz "Source and destination names are identical.\r\n"
file_disk_error_message:
    .asciz "Disk read/write failed.\r\n"
directory_full_message:
    .asciz "Directory is full.\r\n"
disk_full_message:
    .asciz "No free clusters on this volume.\r\n"
file_too_long_message:
    .asciz "Text is too long for one WRITE command.\r\n"
file_corrupt_message:
    .asciz "The FAT12 file chain is invalid.\r\n"
file_saved_prefix:
    .asciz "Saved: "
file_deleted_prefix:
    .asciz "Deleted: "
file_copied_prefix:
    .asciz "Copied: "
file_renamed_prefix:
    .asciz "Renamed to "
dot_name:
    .ascii ".          "
dotdot_name:
    .ascii "..         "
time_label:
    .asciz "BIOS clock: "
time_error:
    .asciz "The BIOS clock could not be read.\r\n"
unknown_command:
    .asciz "Unknown command. Type HELP for the command list.\r\n"
color_usage:
    .asciz "Usage: COLOR CYAN|GREEN|AMBER|WHITE|RED\r\n"
color_changed_message:
    .asciz "Text color updated.\r\n"
reboot_message:
    .asciz "Restarting MYSCREEN...\r\n"
halt_message:
    .asciz "MYSCREEN halted. You can close the virtual machine.\r\n"

.section .data
text_color: .byte 0x07
saved_color: .byte 0x07
cursor_pos: .word 0
input_len:     .byte 0
input_buf:     .space 128, 0
input_raw_buf: .space 128, 0
time_buf:      .space 9, 0

disk_drive: .byte 0
boot_bios_drive: .byte 0
current_drive: .byte 0
setup_autostarted: .byte 0
fs_loaded_drive: .byte 0xFF
fs_ready: .byte 0
path_drive_explicit: .byte 0
path_target_drive: .byte 0
path_print_drive: .byte 0
fs_media_descriptor: .byte 0
io_function: .byte 0
io_retries: .byte 0
fs_fat1_lba: .word 0
fs_fat2_lba: .word 0
fs_fat_sectors: .word 0
fs_root_lba: .word 0
fs_data_lba: .word 0
fs_cluster_count: .word 0
fs_max_cluster: .word 0
fs_sectors_per_cluster: .word 0
fs_entries_per_cluster: .word 0
fs_lba: .word 0
fs_sector_count: .word 0
io_lba: .word 0
disk_packet: .byte 0x10, 0
              .word 1, 0, 0, 1, 0, 0, 0
filename_valid: .byte 0
filename_base_len: .byte 0
filename_ext_len: .byte 0
filename_dot_seen: .byte 0
directory_count: .word 0
file_found: .byte 0
file_command_length: .byte 0
path_separator_seen: .byte 0
path_mode: .byte 0
path_error: .byte 0
path_had_component: .byte 0
path_trailing_separator: .byte 0
path_absolute: .byte 0
path_special_component: .byte 0
path_work_depth: .byte 0
cwd_depth: .byte 0
path_print_depth: .byte 0
path_print_index: .byte 0
path_scan_index: .byte 0
cwd_scan_index: .byte 0
free_candidate_set: .byte 0
dir_error: .byte 0
dir_corrupt: .byte 0
dir_slot_extended: .byte 0
dir_reserve_error: .byte 0
dir_empty_result: .byte 0
copy_dest_exists: .byte 0
copy_error: .byte 0

scan_cluster: .word 0
clusters_to_scan: .word 0
file_cluster: .word 0
file_cluster_sector: .word 0
old_file_cluster: .word 0
chain_cluster: .word 0
chain_next: .word 0
chain_steps: .word 0
file_entry_ptr: .word 0
free_entry_ptr: .word 0
dir_entry_ptr: .word 0
file_content_ptr: .word 0
file_size: .word 0
file_remaining_low: .word 0
file_remaining_high: .word 0
file_sector_bytes: .word 0
file_chain_steps: .word 0
name_source: .word 0
dir_search_cluster: .word 0
dir_entry_cluster: .word 0
dir_chain_tail: .word 0
dir_scan_cluster: .word 0
dir_scan_steps: .word 0
free_entry_cluster: .word 0
free_entry_offset: .word 0
dir_parent_tail: .word 0
dir_new_cluster: .word 0
dir_io_cluster: .word 0
dir_io_lba: .word 0
dir_io_sector_index: .word 0
path_result_parent: .word 0
path_result_cluster: .word 0
path_scan_ptr: .word 0
path_entry_cluster: .word 0
path_print_names_ptr: .word 0
directory_list_cluster: .word 0
new_directory_parent: .word 0
new_directory_cluster: .word 0
rd_target_cluster: .word 0
copy_dest_input_ptr: .word 0
copy_src_parent: .word 0
copy_src_cluster: .word 0
copy_src_size_low: .word 0
copy_src_size_high: .word 0
copy_dest_parent: .word 0
copy_old_dest_cluster: .word 0
copy_new_first: .word 0
copy_new_prev: .word 0
copy_new_cluster: .word 0
copy_remaining_low: .word 0
copy_remaining_high: .word 0
copy_chain_steps: .word 0
copy_src_lba: .word 0
copy_dest_lba: .word 0
copy_sector_index: .word 0
copy_src_drive: .byte 0
copy_dest_drive: .byte 0
copy_src_bios_drive: .byte 0
copy_dest_bios_drive: .byte 0
copy_src_sectors_per_cluster: .word 0
copy_src_data_lba: .word 0
copy_src_fat_lba: .word 0
copy_src_max_cluster: .word 0
copy_src_cluster_count: .word 0
copy_src_chain_steps: .word 0
copy_src_sector_index: .word 0
copy_dest_sector_index: .word 0
copy_sector_remaining: .word 0
copy_src_fat_offset: .word 0
copy_src_next_cluster: .word 0
copy_dest_cluster: .word 0
copy_src_fat_byte0: .byte 0
copy_src_fat_byte1: .byte 0
rename_dest_input_ptr: .word 0
rename_source_parent: .word 0
rename_source_drive: .byte 0
install_lba: .word 0
install_sector_count: .word 0
install_boot_buffer: .space 512, 0
program_args_ptr: .word 0
program_load_segment: .word 0
program_saved_ss: .word 0
program_saved_sp: .word 0
program_old_int20_offset: .word 0
program_old_int20_segment: .word 0
program_old_int21_offset: .word 0
program_old_int21_segment: .word 0
program_depth: .byte 0
# Six words per nesting level: saved stack and previous INT 20h/21h vectors.
program_context_stack: .space 4 * 12, 0
api_program_segment: .word 0
api_output_segment: .word 0
api_output_offset: .word 0
api_path_offset: .word 0
api_start_index: .word 0
api_result_count: .word 0
api_result_total: .word 0
api_entry_ptr: .word 0
api_error: .byte 0

filename_buf: .space 11, 0
display_name: .space 13, 0
copy_src_name: .space 11, 0
rename_source_name: .space 11, 0
rename_dest_name: .space 11, 0
path_work_clusters: .space MAX_PATH_DEPTH * 2, 0
cwd_clusters: .space MAX_PATH_DEPTH * 2, 0
path_work_names: .space MAX_PATH_DEPTH * 11, 0
cwd_names: .space MAX_PATH_DEPTH * 11, 0
io_buffer: .space 512, 0
dir_buffer: .space 2 * 512, 0
fat_buffer: .space 12 * 512, 0
root_buffer: .space 7168, 0
