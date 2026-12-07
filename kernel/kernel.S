.intel_syntax noprefix
.code16
.section .text
.global _start

_start:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x7000
    cld
    sti

    # BIOS VGA mode 03h: 80 columns x 25 rows, color text.
    mov ax, 0x0003
    int 0x10
    mov byte ptr [text_color], 0x07
    call clear_screen
    call draw_welcome

shell_loop:
    # Keep the prompt cyan while preserving the user's selected text color.
    mov al, byte ptr [text_color]
    mov byte ptr [saved_color], al
    mov byte ptr [text_color], 0x0B
    mov si, OFFSET FLAT:prompt
    call puts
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
    mov si, OFFSET FLAT:welcome_line3
    call puts
    mov si, OFFSET FLAT:welcome_blank
    call puts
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
    mov si, OFFSET FLAT:version_message
    call puts
    ret

handle_info:
    mov si, OFFSET FLAT:info_line1
    call puts
    mov si, OFFSET FLAT:info_line2
    call puts
    mov si, OFFSET FLAT:info_line3
    call puts
    mov si, OFFSET FLAT:info_line4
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
    .asciz "  VGA text console (80x25) | BIOS keyboard and clock.\r\n"
welcome_line3:
    .asciz "  Type HELP for commands, or ABOUT for project details.\r\n"
welcome_blank:
    .asciz "\r\n"

kw_help:   .asciz "HELP"
kw_about:  .asciz "ABOUT"
kw_ver:    .asciz "VER"
kw_info:   .asciz "INFO"
kw_time:   .asciz "TIME"
kw_clear:  .asciz "CLEAR"
kw_cls:    .asciz "CLS"
kw_reboot: .asciz "REBOOT"
kw_halt:   .asciz "HALT"
kw_echo:   .asciz "ECHO"
kw_color:  .asciz "COLOR"
prefix_echo:  .asciz "ECHO "
prefix_color: .asciz "COLOR "
kw_cyan:   .asciz "CYAN"
kw_green:  .asciz "GREEN"
kw_amber:  .asciz "AMBER"
kw_white:  .asciz "WHITE"
kw_red:    .asciz "RED"

help_title:
    .asciz "Available commands:\r\n"
help_line1:
    .asciz "  HELP             Show this command list.\r\n"
help_line2:
    .asciz "  ABOUT, VER, INFO  About this OS and its build.\r\n"
help_line3:
    .asciz "  TIME             Read the BIOS real-time clock.\r\n"
help_line4:
    .asciz "  ECHO <text>       Print a line of text.\r\n"
help_line5:
    .asciz "  COLOR <name>      Set CYAN, GREEN, AMBER, WHITE, or RED.\r\n"
help_line6:
    .asciz "  CLEAR / CLS       Clear the display.\r\n"
help_line7:
    .asciz "  REBOOT / HALT     Restart or stop the machine.\r\n"
about_line1:
    .asciz "MYSCREEN is a small, bootable x86 operating system written in assembly.\r\n"
about_line2:
    .asciz "It boots through the PC BIOS and runs its kernel in 16-bit real mode.\r\n"
about_line3:
    .asciz "This early version provides a VGA console and an interactive command shell.\r\n"
version_message:
    .asciz "MYSCREEN OS version 0.1.0 (16-bit real-mode kernel)\r\n"
info_line1:
    .asciz "System: MYSCREEN OS 0.1.0\r\n"
info_line2:
    .asciz "CPU mode: 16-bit x86 real mode (BIOS services).\r\n"
info_line3:
    .asciz "Display: VGA color text, 80 columns x 25 rows.\r\n"
info_line4:
    .asciz "Input: BIOS keyboard; clock: BIOS real-time clock.\r\n"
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
