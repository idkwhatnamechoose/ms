.intel_syntax noprefix
.code16
.section .text
.global _start

.equ VGA_SEGMENT, 0xA000
.equ SCREEN_WIDTH, 320
.equ SCREEN_HEIGHT, 200
.equ PROGRAM_COUNT, 3

.macro FILL_RECT x, y, w, h, c
    mov word ptr [rect_x], \x
    mov word ptr [rect_y], \y
    mov word ptr [rect_w], \w
    mov word ptr [rect_h], \h
    mov byte ptr [rect_color], \c
    call fill_rect
.endm

.macro TEXT_AT x, y, c, label
    mov bx, \x
    mov dx, \y
    mov cl, \c
    mov si, OFFSET FLAT:\label
    call draw_text
.endm

_start:
    cld
    mov byte ptr [selected_item], 0
    mov byte ptr [mouse_click_item], 0xFF
    mov byte ptr [mouse_open], 0
    call enter_graphics
    call init_mouse
    call draw_desktop

desktop_loop:
    mov ah, 0x01
    int 0x16
    jz desktop_idle
    xor ah, ah
    int 0x16
    test al, al
    jz desktop_extended_key
    cmp al, 0x1B
    je desktop_exit
    cmp al, 0x09
    je desktop_next
    cmp al, 0x0D
    je desktop_open
    jmp desktop_loop

desktop_extended_key:
    cmp ah, 0x48
    je desktop_previous
    cmp ah, 0x4B
    je desktop_previous
    cmp ah, 0x50
    je desktop_next
    cmp ah, 0x4D
    je desktop_next
    cmp ah, 0x3B
    je desktop_help
    cmp ah, 0x44
    je desktop_exit
    jmp desktop_loop

desktop_idle:
    call poll_mouse
    cmp byte ptr [mouse_open], 1
    je desktop_mouse_open
    sti
    hlt
    jmp desktop_loop
desktop_mouse_open:
    mov byte ptr [mouse_open], 0
    jmp desktop_open

desktop_previous:
    cmp byte ptr [selected_item], 0
    jne desktop_previous_decrement
    mov byte ptr [selected_item], PROGRAM_COUNT - 1
    jmp desktop_selection_changed
desktop_previous_decrement:
    dec byte ptr [selected_item]
    jmp desktop_selection_changed

desktop_next:
    inc byte ptr [selected_item]
    cmp byte ptr [selected_item], PROGRAM_COUNT
    jb desktop_selection_changed
    mov byte ptr [selected_item], 0
desktop_selection_changed:
    mov byte ptr [mouse_click_item], 0xFF
    call draw_desktop
    jmp desktop_loop

desktop_open:
    cmp byte ptr [selected_item], 0
    je desktop_launch_vc
    cmp byte ptr [selected_item], 1
    je desktop_launch_hello
    jmp desktop_exit

desktop_launch_vc:
    call desktop_hide_mouse
    mov dx, OFFSET FLAT:command_vc
    jmp desktop_run_command
desktop_launch_hello:
    call desktop_hide_mouse
    mov ax, 0x0003
    int 0x10
    mov dx, OFFSET FLAT:command_hello
desktop_run_command:
    mov ah, 0xE1
    int 0x21
    cmp byte ptr [selected_item], 1
    jne desktop_run_return
    xor ah, ah
    int 0x16
desktop_run_return:
    call enter_graphics
    call draw_desktop
    jmp desktop_loop

desktop_help:
    call draw_desktop
    FILL_RECT 54, 63, 212, 76, 8
    FILL_RECT 55, 64, 210, 74, 7
    FILL_RECT 57, 66, 206, 14, 1
    TEXT_AT 62, 70, 15, help_title
    TEXT_AT 65, 88, 0, help_line1
    TEXT_AT 65, 101, 0, help_line2
    TEXT_AT 65, 114, 0, help_line3
    TEXT_AT 65, 127, 0, help_line4
    xor ah, ah
    int 0x16
    call draw_desktop
    jmp desktop_loop

desktop_exit:
    call desktop_hide_mouse
    mov ax, 0x0003
    int 0x10
    int 0x20

desktop_hide_mouse:
    cmp byte ptr [mouse_available], 1
    jne desktop_hide_mouse_done
    mov ax, 2
    int 0x33
desktop_hide_mouse_done:
    ret

enter_graphics:
    mov ax, 0x0013
    int 0x10
    cmp byte ptr [mouse_available], 1
    jne enter_graphics_done
    mov ax, 1
    int 0x33
enter_graphics_done:
    ret

init_mouse:
    push ax
    push bx
    push cx
    push dx
    push es
    xor ax, ax
    mov es, ax
    mov ax, word ptr es:[0x00CC]
    or ax, word ptr es:[0x00CE]
    jz init_mouse_done
    xor ax, ax
    int 0x33
    cmp ax, 0xFFFF
    jne init_mouse_done
    mov byte ptr [mouse_available], 1
    mov ax, 7
    xor cx, cx
    mov dx, 639
    int 0x33
    mov ax, 8
    xor cx, cx
    mov dx, SCREEN_HEIGHT - 1
    int 0x33
    mov ax, 1
    int 0x33
init_mouse_done:
    pop es
    pop dx
    pop cx
    pop bx
    pop ax
    ret

poll_mouse:
    cmp byte ptr [mouse_available], 1
    jne poll_mouse_done
    mov ax, 3
    int 0x33
    test bx, 1
    jz poll_mouse_released
    cmp byte ptr [mouse_last_down], 1
    je poll_mouse_done
    mov byte ptr [mouse_last_down], 1
    shr cx, 1
    cmp dx, 75
    jb poll_mouse_done
    cmp dx, 144
    jae poll_mouse_done
    cmp cx, 45
    jb poll_mouse_done
    cmp cx, 115
    jb poll_mouse_select_first
    cmp cx, 125
    jb poll_mouse_done
    cmp cx, 195
    jb poll_mouse_select_second
    cmp cx, 205
    jb poll_mouse_done
    cmp cx, 275
    jae poll_mouse_done
    mov al, 2
    jmp poll_mouse_click
poll_mouse_select_first:
    xor al, al
    jmp poll_mouse_click
poll_mouse_select_second:
    mov al, 1
poll_mouse_click:
    cmp al, byte ptr [selected_item]
    jne poll_mouse_new_selection
    cmp al, byte ptr [mouse_click_item]
    jne poll_mouse_record_click
    mov byte ptr [mouse_click_item], 0xFF
    mov byte ptr [mouse_open], 1
    jmp poll_mouse_done
poll_mouse_new_selection:
    mov byte ptr [selected_item], al
poll_mouse_record_click:
    mov byte ptr [mouse_click_item], al
    call draw_desktop
    jmp poll_mouse_done
poll_mouse_released:
    mov byte ptr [mouse_last_down], 0
poll_mouse_done:
    ret

draw_desktop:
    FILL_RECT 0, 0, SCREEN_WIDTH, SCREEN_HEIGHT, 3
    TEXT_AT 7, 6, 15, version_line

    # Classic Program Manager window, title bar, menu bar, and client area.
    FILL_RECT 28, 19, 264, 164, 8
    FILL_RECT 29, 20, 262, 162, 7
    FILL_RECT 31, 22, 258, 15, 1
    TEXT_AT 37, 26, 15, window_title
    FILL_RECT 258, 24, 9, 10, 7
    FILL_RECT 270, 24, 9, 10, 7
    FILL_RECT 282, 24, 9, 10, 7
    FILL_RECT 260, 31, 5, 1, 0
    FILL_RECT 272, 26, 5, 5, 15
    FILL_RECT 273, 27, 3, 3, 1
    FILL_RECT 284, 26, 5, 1, 0
    FILL_RECT 284, 31, 5, 1, 0
    FILL_RECT 286, 28, 1, 2, 0
    FILL_RECT 31, 37, 258, 12, 7
    TEXT_AT 37, 40, 0, menu_text

    FILL_RECT 34, 51, 252, 110, 15
    FILL_RECT 40, 55, 240, 14, 1
    TEXT_AT 47, 59, 15, group_title

    # File Manager icon.
    FILL_RECT 67, 81, 28, 23, 0
    FILL_RECT 68, 82, 26, 21, 7
    FILL_RECT 69, 83, 24, 5, 1
    FILL_RECT 69, 89, 24, 13, 15
    FILL_RECT 71, 92, 8, 1, 8
    FILL_RECT 71, 95, 17, 1, 8
    FILL_RECT 71, 98, 14, 1, 8
    TEXT_AT 46, 111, 0, icon_file_manager

    # Hello demo icon.
    FILL_RECT 145, 81, 28, 23, 0
    FILL_RECT 146, 82, 26, 21, 15
    FILL_RECT 146, 83, 26, 5, 1
    TEXT_AT 155, 84, 15, icon_hello_mark
    FILL_RECT 150, 91, 17, 1, 8
    FILL_RECT 150, 95, 17, 1, 8
    FILL_RECT 150, 99, 12, 1, 8
    TEXT_AT 154, 111, 0, icon_hello

    # Command prompt icon.
    FILL_RECT 223, 81, 28, 23, 0
    FILL_RECT 224, 82, 26, 21, 1
    FILL_RECT 226, 86, 21, 14, 0
    TEXT_AT 228, 89, 10, icon_prompt_mark
    TEXT_AT 209, 111, 0, icon_prompt

    FILL_RECT 34, 162, 252, 14, 7
    TEXT_AT 43, 166, 0, status_text

    movzx bx, byte ptr [selected_item]
    shl bx, 1
    mov ax, word ptr [selection_x + bx]
    mov word ptr [frame_x], ax
    mov word ptr [frame_y], 78
    mov word ptr [frame_w], 72
    mov word ptr [frame_h], 62
    call draw_selection_border
    ret

draw_selection_border:
    mov ax, word ptr [frame_x]
    mov word ptr [rect_x], ax
    mov ax, word ptr [frame_y]
    mov word ptr [rect_y], ax
    mov ax, word ptr [frame_w]
    mov word ptr [rect_w], ax
    mov word ptr [rect_h], 1
    mov byte ptr [rect_color], 14
    call fill_rect

    mov ax, word ptr [frame_x]
    mov word ptr [rect_x], ax
    mov ax, word ptr [frame_y]
    add ax, word ptr [frame_h]
    dec ax
    mov word ptr [rect_y], ax
    mov ax, word ptr [frame_w]
    mov word ptr [rect_w], ax
    mov word ptr [rect_h], 1
    mov byte ptr [rect_color], 14
    call fill_rect

    mov ax, word ptr [frame_x]
    mov word ptr [rect_x], ax
    mov ax, word ptr [frame_y]
    mov word ptr [rect_y], ax
    mov word ptr [rect_w], 1
    mov ax, word ptr [frame_h]
    mov word ptr [rect_h], ax
    mov byte ptr [rect_color], 14
    call fill_rect

    mov ax, word ptr [frame_x]
    add ax, word ptr [frame_w]
    dec ax
    mov word ptr [rect_x], ax
    mov ax, word ptr [frame_y]
    mov word ptr [rect_y], ax
    mov word ptr [rect_w], 1
    mov ax, word ptr [frame_h]
    mov word ptr [rect_h], ax
    mov byte ptr [rect_color], 14
    call fill_rect
    ret

fill_rect:
    push ax
    push bx
    push cx
    push dx
    push di
    push es
    mov ax, VGA_SEGMENT
    mov es, ax
    mov ax, word ptr [rect_y]
    mov bx, SCREEN_WIDTH
    mul bx
    add ax, word ptr [rect_x]
    mov di, ax
    mov ax, word ptr [rect_h]
    mov word ptr [rect_rows_left], ax
fill_rect_row:
    mov cx, word ptr [rect_w]
    mov al, byte ptr [rect_color]
    rep stosb
    mov ax, SCREEN_WIDTH
    sub ax, word ptr [rect_w]
    add di, ax
    dec word ptr [rect_rows_left]
    jnz fill_rect_row
    pop es
    pop di
    pop dx
    pop cx
    pop bx
    pop ax
    ret

draw_text:
    push ax
    push bx
    push cx
    push dx
    push si
    mov word ptr [text_x], bx
    mov word ptr [text_y], dx
    mov byte ptr [text_color], cl
draw_text_next:
    lodsb
    test al, al
    jz draw_text_done
    mov byte ptr [text_char], al
    call draw_char
    add word ptr [text_x], 6
    jmp draw_text_next
draw_text_done:
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

draw_char:
    push ax
    push bx
    push cx
    push dx
    push di
    push es
    mov al, byte ptr [text_char]
    cmp al, 'a'
    jb draw_char_map
    cmp al, 'z'
    ja draw_char_map
    sub al, 32
draw_char_map:
    cmp al, 'A'
    jb draw_char_digit
    cmp al, 'Z'
    ja draw_char_digit
    sub al, 'A'
    jmp draw_char_index_ready
draw_char_digit:
    cmp al, '0'
    jb draw_char_punctuation
    cmp al, '9'
    ja draw_char_punctuation
    sub al, '0'
    add al, 26
    jmp draw_char_index_ready
draw_char_punctuation:
    cmp al, ':'
    jne draw_char_hyphen
    mov al, 36
    jmp draw_char_index_ready
draw_char_hyphen:
    cmp al, '-'
    jne draw_char_period
    mov al, 37
    jmp draw_char_index_ready
draw_char_period:
    cmp al, '.'
    jne draw_char_slash
    mov al, 38
    jmp draw_char_index_ready
draw_char_slash:
    cmp al, '/'
    jne draw_char_space
    mov al, 39
    jmp draw_char_index_ready
draw_char_space:
    mov al, 40
draw_char_index_ready:
    mov byte ptr [font_index], al
    movzx ax, byte ptr [font_index]
    mov bx, 7
    mul bx
    add ax, OFFSET FLAT:font_table
    mov word ptr [glyph_ptr], ax
    mov byte ptr [glyph_row], 0
draw_char_row:
    mov bx, word ptr [glyph_ptr]
    mov al, byte ptr [bx]
    mov byte ptr [glyph_bits], al
    mov byte ptr [glyph_col], 0
draw_char_column:
    test byte ptr [glyph_bits], 0x10
    jz draw_char_no_pixel
    movzx ax, byte ptr [glyph_col]
    add ax, word ptr [text_x]
    mov word ptr [pixel_x], ax
    movzx ax, byte ptr [glyph_row]
    add ax, word ptr [text_y]
    mov word ptr [pixel_y], ax
    mov al, byte ptr [text_color]
    mov byte ptr [pixel_color], al
    call put_pixel
draw_char_no_pixel:
    shl byte ptr [glyph_bits], 1
    inc byte ptr [glyph_col]
    cmp byte ptr [glyph_col], 5
    jb draw_char_column
    inc word ptr [glyph_ptr]
    inc byte ptr [glyph_row]
    cmp byte ptr [glyph_row], 7
    jb draw_char_row
    pop es
    pop di
    pop dx
    pop cx
    pop bx
    pop ax
    ret

put_pixel:
    push ax
    push bx
    push dx
    push di
    push es
    mov ax, word ptr [pixel_y]
    mov bx, SCREEN_WIDTH
    mul bx
    add ax, word ptr [pixel_x]
    mov di, ax
    mov ax, VGA_SEGMENT
    mov es, ax
    mov al, byte ptr [pixel_color]
    mov byte ptr es:[di], al
    pop es
    pop di
    pop dx
    pop bx
    pop ax
    ret

command_vc:
    .asciz "VC"
command_hello:
    .asciz "HELLO.COM"
version_line:
    .asciz "MYSCREEN 0.8.0"
window_title:
    .asciz "PROGRAM MANAGER"
menu_text:
    .asciz "FILE  OPTIONS  WINDOW  HELP"
group_title:
    .asciz "MAIN"
icon_file_manager:
    .asciz "FILE MANAGER"
icon_hello:
    .asciz "HELLO"
icon_hello_mark:
    .asciz "H"
icon_prompt:
    .asciz "SHELL"
icon_prompt_mark:
    .asciz "C:"
status_text:
    .asciz "ARROWS SELECT  ENTER OPEN  ESC EXIT"
help_title:
    .asciz "MYSCREEN HELP"
help_line1:
    .asciz "ARROWS OR TAB SELECT AN ICON"
help_line2:
    .asciz "ENTER OPENS FILE MANAGER OR DEMO"
help_line3:
    .asciz "F1 HELP  ESC OR F10 RETURNS TO SHELL"
help_line4:
    .asciz "DOUBLE CLICK OPENS AN ICON"

# 5x7 glyphs: A-Z, 0-9, colon, dash, period, slash, and space.
font_table:
    .byte 14,17,17,31,17,17,17
    .byte 30,17,17,30,17,17,30
    .byte 14,17,16,16,16,17,14
    .byte 30,17,17,17,17,17,30
    .byte 31,16,16,30,16,16,31
    .byte 31,16,16,30,16,16,16
    .byte 14,17,16,23,17,17,15
    .byte 17,17,17,31,17,17,17
    .byte 14,4,4,4,4,4,14
    .byte 7,2,2,2,2,18,12
    .byte 17,18,20,24,20,18,17
    .byte 16,16,16,16,16,16,31
    .byte 17,27,21,21,17,17,17
    .byte 17,25,21,19,17,17,17
    .byte 14,17,17,17,17,17,14
    .byte 30,17,17,30,16,16,16
    .byte 14,17,17,17,21,18,13
    .byte 30,17,17,30,20,18,17
    .byte 15,16,16,14,1,1,30
    .byte 31,4,4,4,4,4,4
    .byte 17,17,17,17,17,17,14
    .byte 17,17,17,17,17,10,4
    .byte 17,17,17,21,21,21,10
    .byte 17,17,10,4,10,17,17
    .byte 17,17,10,4,4,4,4
    .byte 31,1,2,4,8,16,31
    .byte 14,17,19,21,25,17,14
    .byte 4,12,4,4,4,4,14
    .byte 14,17,1,2,4,8,31
    .byte 30,1,1,14,1,1,30
    .byte 2,6,10,18,31,2,2
    .byte 31,16,16,30,1,1,30
    .byte 14,16,16,30,17,17,14
    .byte 31,1,2,4,8,8,8
    .byte 14,17,17,14,17,17,14
    .byte 14,17,17,15,1,1,14
    .byte 0,4,0,0,4,0,0
    .byte 0,0,0,14,0,0,0
    .byte 0,0,0,0,0,4,4
    .byte 1,2,2,4,8,8,16
    .byte 0,0,0,0,0,0,0

.section .data
selected_item: .byte 0
mouse_available: .byte 0
mouse_last_down: .byte 0
mouse_click_item: .byte 0xFF
mouse_open: .byte 0
text_color: .byte 0
text_char: .byte 0
font_index: .byte 0
glyph_bits: .byte 0
glyph_row: .byte 0
glyph_col: .byte 0
rect_color: .byte 0
pixel_color: .byte 0
rect_x: .word 0
rect_y: .word 0
rect_w: .word 0
rect_h: .word 0
rect_rows_left: .word 0
frame_x: .word 0
frame_y: .word 0
frame_w: .word 0
frame_h: .word 0
text_x: .word 0
text_y: .word 0
pixel_x: .word 0
pixel_y: .word 0
glyph_ptr: .word 0
selection_x: .word 45, 124, 203
