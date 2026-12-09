.intel_syntax noprefix
.code16
.section .text
.global _start

.equ VC_PAGE_SIZE, 18
.equ VC_ENTRY_SIZE, 32
.equ VC_PANEL_WIDTH, 39
.equ VC_PATH_SIZE, 128

_start:
    mov byte ptr [active_panel], 0
    mov word ptr [panel_selected], 0
    mov word ptr [panel_selected + 2], 0
    mov word ptr [panel_scroll], 0
    mov word ptr [panel_scroll + 2], 0
    mov ax, 0x0003
    int 0x10
    call render_screen

vc_main_loop:
    xor ah, ah
    int 0x16
    test al, al
    jz vc_extended_key
    cmp al, 0x1B
    je vc_exit
    cmp al, 0x09
    je vc_switch_panel
    cmp al, 0x0D
    je vc_open_selected
    cmp al, 0x08
    je vc_go_parent
    jmp vc_main_loop

vc_extended_key:
    cmp ah, 0x48
    je vc_move_up
    cmp ah, 0x50
    je vc_move_down
    cmp ah, 0x49
    je vc_page_up
    cmp ah, 0x51
    je vc_page_down
    cmp ah, 0x47
    je vc_home
    cmp ah, 0x4F
    je vc_end
    cmp ah, 0x4B
    je vc_switch_panel
    cmp ah, 0x4D
    je vc_switch_panel
    cmp ah, 0x3B
    je vc_help
    cmp ah, 0x3C
    je vc_toggle_drive
    cmp ah, 0x3D
    je vc_view
    cmp ah, 0x3F
    je vc_copy
    cmp ah, 0x40
    je vc_rename
    cmp ah, 0x41
    je vc_mkdir
    cmp ah, 0x42
    je vc_delete
    cmp ah, 0x44
    je vc_exit
    jmp vc_main_loop

vc_move_up:
    call active_state_offset
    cmp word ptr [panel_selected + bx], 0
    je vc_main_loop
    dec word ptr [panel_selected + bx]
    call keep_selection_visible
    call render_screen
    jmp vc_main_loop

vc_move_down:
    call active_state_offset
    mov ax, word ptr [panel_selected + bx]
    cmp ax, word ptr [panel_total + bx]
    jae vc_main_loop
    inc word ptr [panel_selected + bx]
    call keep_selection_visible
    call render_screen
    jmp vc_main_loop

vc_page_up:
    call active_state_offset
    mov ax, word ptr [panel_selected + bx]
    cmp ax, VC_PAGE_SIZE
    jae vc_page_up_subtract
    xor ax, ax
    jmp vc_page_up_store
vc_page_up_subtract:
    sub ax, VC_PAGE_SIZE
vc_page_up_store:
    mov word ptr [panel_selected + bx], ax
    call keep_selection_visible
    call render_screen
    jmp vc_main_loop

vc_page_down:
    call active_state_offset
    mov ax, word ptr [panel_selected + bx]
    add ax, VC_PAGE_SIZE
    mov dx, word ptr [panel_total + bx]
    test dx, dx
    jz vc_main_loop
    dec dx
    cmp ax, dx
    jbe vc_page_down_store
    mov ax, dx
vc_page_down_store:
    mov word ptr [panel_selected + bx], ax
    call keep_selection_visible
    call render_screen
    jmp vc_main_loop

vc_home:
    call active_state_offset
    mov word ptr [panel_selected + bx], 0
    mov word ptr [panel_scroll + bx], 0
    call render_screen
    jmp vc_main_loop

vc_end:
    call active_state_offset
    mov ax, word ptr [panel_total + bx]
    test ax, ax
    jz vc_main_loop
    dec ax
    mov word ptr [panel_selected + bx], ax
    call keep_selection_visible
    call render_screen
    jmp vc_main_loop

vc_switch_panel:
    xor byte ptr [active_panel], 1
    call render_screen
    jmp vc_main_loop

vc_toggle_drive:
    call active_path
    cmp byte ptr [si], 'A'
    jne vc_drive_to_a
    mov byte ptr [si], 'C'
    jmp vc_drive_reset
vc_drive_to_a:
    mov byte ptr [si], 'A'
vc_drive_reset:
    mov byte ptr [si + 2], 0x5C
    mov byte ptr [si + 3], 0
    call active_state_offset
    mov word ptr [panel_selected + bx], 0
    mov word ptr [panel_scroll + bx], 0
    call render_screen
    jmp vc_main_loop

vc_open_selected:
    call get_selected_entry
    jc vc_main_loop
    test byte ptr [di + 11], 0x10
    jz vc_main_loop
    mov word ptr [entry_ptr], di
    call active_path
    call append_directory_name
    jc vc_path_too_long
    call active_state_offset
    mov word ptr [panel_selected + bx], 0
    mov word ptr [panel_scroll + bx], 0
    call render_screen
    jmp vc_main_loop
vc_path_too_long:
    mov si, OFFSET FLAT:path_too_long_notice
    call show_notice
    jmp vc_main_loop

vc_go_parent:
    call active_path
    mov di, si
vc_parent_find_end:
    cmp byte ptr [di], 0
    je vc_parent_check_root
    inc di
    jmp vc_parent_find_end
vc_parent_check_root:
    mov ax, di
    sub ax, si
    cmp ax, 4
    jb vc_main_loop
    dec di
vc_parent_find_separator:
    cmp byte ptr [di], 0x5C
    je vc_parent_separator_found
    cmp di, si
    jbe vc_main_loop
    dec di
    jmp vc_parent_find_separator
vc_parent_separator_found:
    cmp di, si
    je vc_main_loop
    mov byte ptr [di], 0
    mov ax, di
    sub ax, si
    cmp ax, 2
    jne vc_parent_reset
    mov byte ptr [di], 0x5C
    mov byte ptr [di + 1], 0
vc_parent_reset:
    call active_state_offset
    mov word ptr [panel_selected + bx], 0
    mov word ptr [panel_scroll + bx], 0
    call render_screen
    jmp vc_main_loop

vc_help:
    mov ax, 0x0003
    int 0x10
    mov si, OFFSET FLAT:help_text
    call bios_puts
    mov si, OFFSET FLAT:press_key_text
    call bios_puts
    xor ah, ah
    int 0x16
    call render_screen
    jmp vc_main_loop

vc_view:
    call get_selected_entry
    jc vc_main_loop
    test byte ptr [di + 11], 0x10
    jnz vc_main_loop
    mov word ptr [entry_ptr], di
    mov di, OFFSET FLAT:command_buffer
    mov si, OFFSET FLAT:cmd_type
    call append_z
    call append_active_full_path
    mov byte ptr [di], 0
    mov byte ptr [command_row], 0
    call execute_command
    jmp vc_main_loop

vc_copy:
    call get_selected_entry
    jc vc_main_loop
    test byte ptr [di + 11], 0x10
    jnz vc_copy_directory_notice
    mov word ptr [entry_ptr], di
    call active_path
    mov al, byte ptr [si]
    mov byte ptr [source_drive], al
    mov al, byte ptr [active_panel]
    xor al, 1
    call panel_path
    mov al, byte ptr [source_drive]
    cmp byte ptr [si], al
    jne vc_copy_cross_drive_notice
    mov di, OFFSET FLAT:command_buffer
    mov si, OFFSET FLAT:cmd_copy
    call append_z
    call append_active_full_path
    mov byte ptr [di], ' '
    inc di
    mov al, byte ptr [active_panel]
    xor al, 1
    call panel_path
    call append_z
    call append_path_separator
    call append_entry_name
    mov byte ptr [di], 0
    mov byte ptr [command_row], 22
    call execute_command
    jmp vc_main_loop
vc_copy_directory_notice:
    mov si, OFFSET FLAT:copy_directory_notice
    call show_notice
    jmp vc_main_loop
vc_copy_cross_drive_notice:
    mov si, OFFSET FLAT:cross_drive_notice
    call show_notice
    jmp vc_main_loop

vc_rename:
    call get_selected_entry
    jc vc_main_loop
    mov word ptr [entry_ptr], di
    mov ax, 0x0003
    int 0x10
    mov si, OFFSET FLAT:rename_prompt
    call bios_puts
    call read_short_name
    cmp byte ptr [name_cancelled], 1
    je vc_rename_return
    cmp byte ptr [new_name], 0
    je vc_rename_return
    mov di, OFFSET FLAT:command_buffer
    mov si, OFFSET FLAT:cmd_rename
    call append_z
    call append_active_full_path
    mov byte ptr [di], ' '
    inc di
    mov si, OFFSET FLAT:new_name
    call append_z
    mov byte ptr [di], 0
    mov byte ptr [command_row], 22
    call execute_command
    jmp vc_main_loop
vc_rename_return:
    call render_screen
    jmp vc_main_loop

vc_mkdir:
    mov ax, 0x0003
    int 0x10
    mov si, OFFSET FLAT:mkdir_prompt
    call bios_puts
    call read_short_name
    cmp byte ptr [name_cancelled], 1
    je vc_mkdir_return
    cmp byte ptr [new_name], 0
    je vc_mkdir_return
    mov di, OFFSET FLAT:command_buffer
    mov si, OFFSET FLAT:cmd_mkdir
    call append_z
    call active_path
    call append_z
    call append_path_separator
    mov si, OFFSET FLAT:new_name
    call append_z
    mov byte ptr [di], 0
    mov byte ptr [command_row], 22
    call execute_command
    jmp vc_main_loop
vc_mkdir_return:
    call render_screen
    jmp vc_main_loop

vc_delete:
    call get_selected_entry
    jc vc_main_loop
    mov word ptr [entry_ptr], di
    mov ax, 0x0003
    int 0x10
    mov si, OFFSET FLAT:delete_prompt
    call bios_puts
    xor ah, ah
    int 0x16
    cmp al, 'y'
    je vc_delete_confirmed
    cmp al, 'Y'
    jne vc_delete_return
vc_delete_confirmed:
    mov di, OFFSET FLAT:command_buffer
    mov si, word ptr [entry_ptr]
    test byte ptr [si + 11], 0x10
    jz vc_delete_file
    mov si, OFFSET FLAT:cmd_rmdir
    jmp vc_delete_build
vc_delete_file:
    mov si, OFFSET FLAT:cmd_delete
vc_delete_build:
    call append_z
    call append_active_full_path
    mov byte ptr [di], 0
    mov byte ptr [command_row], 22
    call execute_command
    jmp vc_main_loop
vc_delete_return:
    call render_screen
    jmp vc_main_loop

vc_exit:
    mov ah, 0x02
    mov bh, 0
    mov dh, 23
    mov dl, 0
    int 0x10
    mov ax, 0x4C00
    int 0x21

# BX is the two-byte state-array offset of the active panel.
active_state_offset:
    movzx bx, byte ptr [active_panel]
    shl bx, 1
    ret

active_path:
    mov al, byte ptr [active_panel]
    jmp panel_path

# AL=panel number; return SI=path buffer.
panel_path:
    test al, al
    jnz panel_path_right
    mov si, OFFSET FLAT:left_path
    ret
panel_path_right:
    mov si, OFFSET FLAT:right_path
    ret

# Refresh the shared entry window for active_panel; error is in CF.
load_active_window:
    mov al, byte ptr [active_panel]
    mov byte ptr [current_panel], al
    jmp load_panel_window

# DI points to the selected entry in entry_window; CF means none.
get_selected_entry:
    call load_active_window
    jc get_selected_entry_missing
    call active_state_offset
    mov ax, word ptr [panel_selected + bx]
    mov dx, word ptr [panel_scroll + bx]
    cmp ax, dx
    jb get_selected_entry_missing
    sub ax, dx
    cmp ax, VC_PAGE_SIZE
    jae get_selected_entry_missing
    cmp ax, word ptr [panel_page_count + bx]
    jae get_selected_entry_missing
    shl ax, 5
    mov di, OFFSET FLAT:entry_window
    add di, ax
    clc
    ret
get_selected_entry_missing:
    stc
    ret

keep_selection_visible:
    call active_state_offset
    mov ax, word ptr [panel_selected + bx]
    cmp ax, word ptr [panel_scroll + bx]
    jae keep_selection_check_bottom
    mov word ptr [panel_scroll + bx], ax
    ret
keep_selection_check_bottom:
    mov dx, word ptr [panel_scroll + bx]
    add dx, VC_PAGE_SIZE
    cmp ax, dx
    jb keep_selection_done
    sub ax, VC_PAGE_SIZE - 1
    mov word ptr [panel_scroll + bx], ax
keep_selection_done:
    ret

# Append a NUL-terminated string from DS:SI to DS:DI, leaving DI at the NUL.
append_z:
append_z_loop:
    lodsb
    test al, al
    jz append_z_done
    mov byte ptr [di], al
    inc di
    jmp append_z_loop
append_z_done:
    ret

append_entry_name:
    mov si, word ptr [entry_ptr]
    mov cx, 8
append_entry_base:
    mov al, byte ptr [si]
    cmp al, ' '
    je append_entry_extension
    mov byte ptr [di], al
    inc di
    inc si
    loop append_entry_base
append_entry_extension:
    mov si, word ptr [entry_ptr]
    add si, 8
    cmp byte ptr [si], ' '
    je append_entry_name_done
    mov byte ptr [di], '.'
    inc di
    mov cx, 3
append_entry_ext:
    mov al, byte ptr [si]
    cmp al, ' '
    je append_entry_name_done
    mov byte ptr [di], al
    inc di
    inc si
    loop append_entry_ext
append_entry_name_done:
    ret

append_active_full_path:
    call active_path
    call append_z
    call append_path_separator
    call append_entry_name
    ret

append_path_separator:
    cmp byte ptr [di - 1], 0x5C
    je append_path_separator_done
    mov byte ptr [di], 0x5C
    inc di
append_path_separator_done:
    ret

append_directory_name:
    mov di, si
append_directory_find_end:
    cmp byte ptr [di], 0
    je append_directory_measure
    inc di
    jmp append_directory_find_end
append_directory_measure:
    mov ax, di
    sub ax, si
    mov bx, ax
    cmp byte ptr [di - 1], 0x5C
    je append_directory_measure_name
    inc bx
append_directory_measure_name:
    xor dx, dx
    mov si, word ptr [entry_ptr]
    mov cx, 8
append_directory_count_base:
    cmp byte ptr [si], ' '
    je append_directory_count_ext
    inc dx
    inc si
    loop append_directory_count_base
append_directory_count_ext:
    mov si, word ptr [entry_ptr]
    add si, 8
    cmp byte ptr [si], ' '
    je append_directory_check_length
    inc dx
    mov cx, 3
append_directory_count_extension:
    cmp byte ptr [si], ' '
    je append_directory_check_length
    inc dx
    inc si
    loop append_directory_count_extension
append_directory_check_length:
    add bx, dx
    cmp bx, VC_PATH_SIZE - 1
    ja append_directory_too_long
    cmp byte ptr [di - 1], 0x5C
    je append_directory_copy
    mov byte ptr [di], 0x5C
    inc di
append_directory_copy:
    mov word ptr [path_write_ptr], di
    mov si, word ptr [entry_ptr]
    mov cx, 8
append_directory_copy_base:
    mov al, byte ptr [si]
    cmp al, ' '
    je append_directory_copy_ext_start
    mov di, word ptr [path_write_ptr]
    mov byte ptr [di], al
    inc di
    mov word ptr [path_write_ptr], di
    inc si
    loop append_directory_copy_base
append_directory_copy_ext_start:
    mov si, word ptr [entry_ptr]
    add si, 8
    cmp byte ptr [si], ' '
    je append_directory_terminate
    mov di, word ptr [path_write_ptr]
    mov byte ptr [di], '.'
    inc di
    mov word ptr [path_write_ptr], di
    mov cx, 3
append_directory_copy_ext:
    mov al, byte ptr [si]
    cmp al, ' '
    je append_directory_terminate
    mov di, word ptr [path_write_ptr]
    mov byte ptr [di], al
    inc di
    mov word ptr [path_write_ptr], di
    inc si
    loop append_directory_copy_ext
append_directory_terminate:
    mov di, word ptr [path_write_ptr]
    mov byte ptr [di], 0
    clc
    ret
append_directory_too_long:
    stc
    ret

render_screen:
    call ui_clear
    mov byte ptr [ui_attr], 0x70
    mov byte ptr [ui_row], 0
    mov byte ptr [ui_col], 0
    call ui_set_pos
    mov si, OFFSET FLAT:title_left
    mov cx, VC_PANEL_WIDTH
    call ui_field
    mov byte ptr [ui_row], 0
    mov byte ptr [ui_col], 40
    call ui_set_pos
    mov si, OFFSET FLAT:title_right
    mov cx, VC_PANEL_WIDTH
    call ui_field

    mov byte ptr [ui_row], 1
    mov byte ptr [ui_col], 0
    call ui_set_pos
    mov al, 0
    call panel_header_attr
    mov si, OFFSET FLAT:left_path
    mov cx, VC_PANEL_WIDTH
    call ui_field
    mov byte ptr [ui_row], 1
    mov byte ptr [ui_col], 40
    call ui_set_pos
    mov al, 1
    call panel_header_attr
    mov si, OFFSET FLAT:right_path
    mov cx, VC_PANEL_WIDTH
    call ui_field

    mov byte ptr [ui_attr], 0x70
    mov byte ptr [ui_row], 2
    mov byte ptr [ui_col], 0
    call ui_set_pos
    mov si, OFFSET FLAT:column_header
    mov cx, VC_PANEL_WIDTH
    call ui_field
    mov byte ptr [ui_row], 2
    mov byte ptr [ui_col], 40
    call ui_set_pos
    mov si, OFFSET FLAT:column_header
    mov cx, VC_PANEL_WIDTH
    call ui_field

    mov al, 0
    call render_panel
    mov al, 1
    call render_panel
    call draw_panel_summaries

    mov byte ptr [ui_attr], 0x1F
    mov byte ptr [ui_row], 22
    mov byte ptr [ui_col], 0
    call ui_set_pos
    mov si, OFFSET FLAT:hint_left
    mov cx, VC_PANEL_WIDTH
    call ui_field
    mov byte ptr [ui_row], 22
    mov byte ptr [ui_col], 40
    call ui_set_pos
    mov si, OFFSET FLAT:hint_right
    mov cx, VC_PANEL_WIDTH
    call ui_field
    mov byte ptr [ui_attr], 0x70
    mov byte ptr [ui_row], 23
    mov byte ptr [ui_col], 0
    call ui_set_pos
    mov si, OFFSET FLAT:function_left
    mov cx, VC_PANEL_WIDTH
    call ui_field
    mov byte ptr [ui_row], 23
    mov byte ptr [ui_col], 40
    call ui_set_pos
    mov si, OFFSET FLAT:function_right
    mov cx, VC_PANEL_WIDTH
    call ui_field
    call draw_panel_borders
    ret

panel_header_attr:
    cmp al, byte ptr [active_panel]
    jne panel_header_inactive
    mov byte ptr [ui_attr], 0x70
    ret
panel_header_inactive:
    mov byte ptr [ui_attr], 0x17
    ret

ui_clear:
    push ax
    push cx
    push di
    push es
    mov ax, 0xB800
    mov es, ax
    xor di, di
    mov ax, 0x1F20
    mov cx, 2000
    cld
    rep stosw
    pop es
    pop di
    pop cx
    pop ax
    ret

ui_set_pos:
    push ax
    push bx
    movzx ax, byte ptr [ui_row]
    mov bx, 80
    mul bx
    movzx bx, byte ptr [ui_col]
    add ax, bx
    mov word ptr [ui_pos], ax
    pop bx
    pop ax
    ret

ui_putc:
    push bx
    push di
    push es
    mov bx, 0xB800
    mov es, bx
    mov di, word ptr [ui_pos]
    shl di, 1
    mov ah, byte ptr [ui_attr]
    mov word ptr es:[di], ax
    inc word ptr [ui_pos]
    pop es
    pop di
    pop bx
    ret

ui_puts:
    push ax
    push si
ui_puts_loop:
    lodsb
    test al, al
    jz ui_puts_done
    call ui_putc
    jmp ui_puts_loop
ui_puts_done:
    pop si
    pop ax
    ret

ui_field:
    push ax
    push bx
    push cx
    push si
    mov bx, cx
ui_field_loop:
    test bx, bx
    jz ui_field_done
    lodsb
    test al, al
    jz ui_field_pad
    call ui_putc
    dec bx
    jmp ui_field_loop
ui_field_pad:
    mov al, ' '
ui_field_pad_loop:
    call ui_putc
    dec bx
    jnz ui_field_pad_loop
ui_field_done:
    pop si
    pop cx
    pop bx
    pop ax
    ret

render_panel:
    mov byte ptr [current_panel], al
    movzx bx, al
    shl bx, 1
    mov ax, word ptr [panel_scroll + bx]
    mov word ptr [old_panel_scroll], ax
    call load_panel_window
    movzx bx, byte ptr [current_panel]
    shl bx, 1
    cmp word ptr [panel_error + bx], 0
    jne render_panel_rows
    mov ax, word ptr [panel_total + bx]
    test ax, ax
    jnz render_panel_clamp_selection
    mov word ptr [panel_selected + bx], 0
    mov word ptr [panel_scroll + bx], 0
    jmp render_panel_reload_if_needed
render_panel_clamp_selection:
    mov ax, word ptr [panel_selected + bx]
    cmp ax, word ptr [panel_total + bx]
    jb render_panel_clamp_scroll
    mov ax, word ptr [panel_total + bx]
    dec ax
    mov word ptr [panel_selected + bx], ax
render_panel_clamp_scroll:
    mov ax, word ptr [panel_selected + bx]
    cmp ax, word ptr [panel_scroll + bx]
    jae render_panel_check_bottom
    mov word ptr [panel_scroll + bx], ax
    jmp render_panel_reload_if_needed
render_panel_check_bottom:
    mov dx, word ptr [panel_scroll + bx]
    add dx, VC_PAGE_SIZE
    cmp ax, dx
    jb render_panel_reload_if_needed
    sub ax, VC_PAGE_SIZE - 1
    mov word ptr [panel_scroll + bx], ax
render_panel_reload_if_needed:
    mov ax, word ptr [panel_scroll + bx]
    cmp ax, word ptr [old_panel_scroll]
    je render_panel_rows
    mov al, byte ptr [current_panel]
    call load_panel_window
render_panel_rows:
    mov word ptr [row_index], 0
render_panel_row_loop:
    mov ax, word ptr [row_index]
    cmp ax, VC_PAGE_SIZE
    jae render_panel_rows_done
    mov byte ptr [ui_row], 3
    add byte ptr [ui_row], al
    cmp byte ptr [current_panel], 0
    jne render_panel_right_column
    mov byte ptr [ui_col], 0
    jmp render_panel_position
render_panel_right_column:
    mov byte ptr [ui_col], 40
render_panel_position:
    call ui_set_pos
    mov ax, word ptr [ui_pos]
    add ax, VC_PANEL_WIDTH
    mov word ptr [row_end], ax
    movzx bx, byte ptr [current_panel]
    shl bx, 1
    mov ax, word ptr [row_index]
    cmp ax, word ptr [panel_page_count + bx]
    jae render_panel_blank
    mov dx, word ptr [row_index]
    add dx, word ptr [panel_scroll + bx]
    cmp dx, word ptr [panel_selected + bx]
    jne render_panel_normal
    mov al, byte ptr [current_panel]
    cmp al, byte ptr [active_panel]
    jne render_panel_inactive
    mov byte ptr [ui_attr], 0x70
    jmp render_panel_marker
render_panel_inactive:
    mov byte ptr [ui_attr], 0x17
    jmp render_panel_marker
render_panel_normal:
    mov byte ptr [ui_attr], 0x1F
render_panel_marker:
    mov al, ' '
    cmp dx, word ptr [panel_selected + bx]
    jne render_panel_marker_ready
    mov al, '>'
render_panel_marker_ready:
    call ui_putc
    mov ax, word ptr [row_index]
    mov bx, VC_ENTRY_SIZE
    mul bx
    add ax, OFFSET FLAT:entry_window
    mov word ptr [entry_ptr], ax
    call ui_put_fat_name
    mov ax, word ptr [row_end]
    sub ax, VC_PANEL_WIDTH - 14
    mov word ptr [ui_target_pos], ax
    call ui_pad_to_target
    mov si, OFFSET FLAT:tag_file
    mov di, word ptr [entry_ptr]
    test byte ptr [di + 11], 0x10
    jz render_panel_tag
    mov si, OFFSET FLAT:tag_directory
render_panel_tag:
    call ui_puts
    mov ax, word ptr [row_end]
    mov word ptr [ui_target_pos], ax
    call ui_pad_to_target
    jmp render_panel_next_row
render_panel_blank:
    mov byte ptr [ui_attr], 0x1F
    mov ax, word ptr [row_end]
    mov word ptr [ui_target_pos], ax
    call ui_pad_to_target
render_panel_next_row:
    inc word ptr [row_index]
    jmp render_panel_row_loop
render_panel_rows_done:
    movzx bx, byte ptr [current_panel]
    shl bx, 1
    cmp word ptr [panel_error + bx], 0
    jne render_panel_error
    cmp word ptr [panel_total + bx], 0
    jne render_panel_done
    cmp byte ptr [current_panel], 0
    jne render_panel_empty_right
    mov byte ptr [ui_row], 3
    mov byte ptr [ui_col], 1
    jmp render_panel_empty_pos
render_panel_empty_right:
    mov byte ptr [ui_row], 3
    mov byte ptr [ui_col], 41
render_panel_empty_pos:
    call ui_set_pos
    mov si, OFFSET FLAT:empty_directory
    call ui_puts
    jmp render_panel_done
render_panel_error:
    cmp byte ptr [current_panel], 0
    jne render_panel_error_right
    mov byte ptr [ui_row], 3
    mov byte ptr [ui_col], 1
    jmp render_panel_error_pos
render_panel_error_right:
    mov byte ptr [ui_row], 3
    mov byte ptr [ui_col], 41
render_panel_error_pos:
    call ui_set_pos
    mov si, OFFSET FLAT:unavailable_text
    call ui_puts
render_panel_done:
    ret

# AL=0/1, issue the custom directory-window API and save counts.
load_panel_window:
    movzx bx, byte ptr [current_panel]
    shl bx, 1
    mov cx, word ptr [panel_scroll + bx]
    mov al, byte ptr [current_panel]
    call panel_path
    mov dx, si
    mov di, OFFSET FLAT:entry_window
    mov ax, 0xE000
    int 0x21
    jc load_panel_error
    movzx bx, byte ptr [current_panel]
    shl bx, 1
    mov word ptr [panel_page_count + bx], ax
    mov word ptr [panel_total + bx], dx
    mov word ptr [panel_error + bx], 0
    clc
    ret
load_panel_error:
    movzx bx, byte ptr [current_panel]
    shl bx, 1
    mov word ptr [panel_error + bx], 1
    mov word ptr [panel_page_count + bx], 0
    mov word ptr [panel_total + bx], 0
    stc
    ret

ui_put_fat_name:
    push ax
    push cx
    push si
    mov si, word ptr [entry_ptr]
    mov cx, 8
ui_put_fat_base:
    mov al, byte ptr [si]
    cmp al, ' '
    je ui_put_fat_ext_start
    call ui_putc
    inc si
    loop ui_put_fat_base
ui_put_fat_ext_start:
    mov si, word ptr [entry_ptr]
    add si, 8
    cmp byte ptr [si], ' '
    je ui_put_fat_done
    mov al, '.'
    call ui_putc
    mov cx, 3
ui_put_fat_ext_loop:
    mov al, byte ptr [si]
    cmp al, ' '
    je ui_put_fat_done
    call ui_putc
    inc si
    loop ui_put_fat_ext_loop
ui_put_fat_done:
    pop si
    pop cx
    pop ax
    ret

ui_pad_to_target:
    mov ax, word ptr [ui_pos]
    cmp ax, word ptr [ui_target_pos]
    jae ui_pad_done
    mov al, ' '
    call ui_putc
    jmp ui_pad_to_target
ui_pad_done:
    ret

draw_panel_summaries:
    mov al, 0
    call draw_panel_summary
    mov al, 1
    call draw_panel_summary
    ret

draw_panel_summary:
    mov byte ptr [current_panel], al
    mov byte ptr [ui_row], 21
    cmp al, 0
    jne draw_panel_summary_right
    mov byte ptr [ui_col], 0
    jmp draw_panel_summary_position
draw_panel_summary_right:
    mov byte ptr [ui_col], 40
draw_panel_summary_position:
    call ui_set_pos
    mov ax, word ptr [ui_pos]
    add ax, VC_PANEL_WIDTH
    mov word ptr [ui_target_pos], ax
    mov al, byte ptr [current_panel]
    call panel_header_attr
    movzx bx, byte ptr [current_panel]
    shl bx, 1
    cmp word ptr [panel_error + bx], 0
    je draw_panel_summary_count
    mov si, OFFSET FLAT:unavailable_text
    call ui_puts
    jmp draw_panel_summary_pad
draw_panel_summary_count:
    mov ax, word ptr [panel_total + bx]
    call ui_put_u16
    mov si, OFFSET FLAT:items_text
    call ui_puts
draw_panel_summary_pad:
    call ui_pad_to_target
    ret

ui_put_u16:
    push ax
    push bx
    push cx
    push dx
    test ax, ax
    jnz ui_put_u16_divide
    mov al, '0'
    call ui_putc
    jmp ui_put_u16_done
ui_put_u16_divide:
    xor cx, cx
    mov bx, 10
ui_put_u16_loop:
    xor dx, dx
    div bx
    push dx
    inc cx
    test ax, ax
    jnz ui_put_u16_loop
ui_put_u16_emit:
    pop dx
    mov al, dl
    add al, '0'
    call ui_putc
    loop ui_put_u16_emit
ui_put_u16_done:
    pop dx
    pop cx
    pop bx
    pop ax
    ret

draw_panel_borders:
    mov byte ptr [ui_attr], 0x1E
    mov byte ptr [border_row], 0
draw_panel_border_loop:
    mov al, byte ptr [border_row]
    mov byte ptr [ui_row], al
    mov byte ptr [ui_col], 39
    call ui_set_pos
    mov al, '|'
    call ui_putc
    mov byte ptr [ui_col], 79
    call ui_set_pos
    mov al, '|'
    call ui_putc
    inc byte ptr [border_row]
    cmp byte ptr [border_row], 25
    jb draw_panel_border_loop
    ret

execute_command:
    mov ax, 0x0003
    int 0x10
    mov ah, 0x02
    mov bh, 0
    mov dh, byte ptr [command_row]
    mov dl, 0
    int 0x10
    mov dx, OFFSET FLAT:command_buffer
    mov ax, 0xE100
    int 0x21
    jc execute_command_error
    mov si, OFFSET FLAT:press_key_text
    call bios_puts
    jmp execute_command_wait
execute_command_error:
    mov si, OFFSET FLAT:api_error_text
    call bios_puts
execute_command_wait:
    xor ah, ah
    int 0x16
    call render_screen
    ret

show_notice:
    mov ax, 0x0003
    int 0x10
    call bios_puts
    mov si, OFFSET FLAT:press_key_text
    call bios_puts
    xor ah, ah
    int 0x16
    call render_screen
    ret

read_short_name:
    mov byte ptr [name_cancelled], 0
    mov byte ptr [name_length], 0
    mov byte ptr [new_name], 0
    mov di, OFFSET FLAT:new_name
read_short_name_key:
    xor ah, ah
    int 0x16
    test al, al
    jz read_short_name_key
    cmp al, 0x1B
    je read_short_name_cancel
    cmp al, 0x0D
    je read_short_name_done
    cmp al, 0x08
    je read_short_name_backspace
    cmp al, 0x20
    jb read_short_name_key
    cmp al, 0x7E
    ja read_short_name_key
    cmp byte ptr [name_length], 12
    jae read_short_name_key
    cmp al, 'a'
    jb read_short_name_store
    cmp al, 'z'
    ja read_short_name_store
    sub al, 32
read_short_name_store:
    mov byte ptr [di], al
    inc di
    mov byte ptr [di], 0
    inc byte ptr [name_length]
    call bios_putc
    jmp read_short_name_key
read_short_name_backspace:
    cmp byte ptr [name_length], 0
    je read_short_name_key
    dec di
    dec byte ptr [name_length]
    mov byte ptr [di], 0
    mov al, 0x08
    call bios_putc
    mov al, ' '
    call bios_putc
    mov al, 0x08
    call bios_putc
    jmp read_short_name_key
read_short_name_cancel:
    mov byte ptr [name_cancelled], 1
read_short_name_done:
    ret

bios_puts:
    push ax
    push si
bios_puts_loop:
    lodsb
    test al, al
    jz bios_puts_done
    call bios_putc
    jmp bios_puts_loop
bios_puts_done:
    pop si
    pop ax
    ret

bios_putc:
    push ax
    push bx
    mov ah, 0x0E
    mov bx, 0x0007
    int 0x10
    pop bx
    pop ax
    ret

.section .rodata
title_left:
    .asciz "  MYSCREEN COMMANDER"
title_right:
    .asciz " F1 Help  |  F10 Exit"
column_header:
    .asciz " Name              Type"
function_left:
    .asciz "F1 Help  F2 Drive  F3 View"
function_right:
    .asciz "F5 Copy F6 Ren F7 MkDir F8 Del F10 Exit"
hint_left:
    .asciz "Tab/Left/Right: switch panel"
hint_right:
    .asciz "Enter: open  Backspace: parent"
tag_directory:
    .asciz "<DIR>"
tag_file:
    .asciz "FILE"
items_text:
    .asciz " items"
empty_directory:
    .asciz "[empty directory]"
unavailable_text:
    .asciz "[drive/path unavailable]"
path_too_long_notice:
    .asciz "Directory path is too long for this panel.\r\n"
cmd_type:
    .asciz "TYPE "
cmd_copy:
    .asciz "COPY "
cmd_rename:
    .asciz "REN "
cmd_mkdir:
    .asciz "MD "
cmd_delete:
    .asciz "DEL "
cmd_rmdir:
    .asciz "RD "
rename_prompt:
    .asciz "Rename selected item to (8.3): "
mkdir_prompt:
    .asciz "New directory name (8.3): "
delete_prompt:
    .asciz "Delete selected entry? Y/N: "
press_key_text:
    .asciz "\r\nPress any key to return to the panels...\r\n"
help_text:
    .asciz "MYSCREEN COMMANDER\r\n\r\n"
    .asciz "Up/Down or PgUp/PgDn: move selection\r\n"
    .asciz "Tab or Left/Right: change active panel\r\n"
    .asciz "Enter: open directory; Backspace: parent directory\r\n"
    .asciz "F2: switch active panel between A: and C:\r\n"
    .asciz "F3: view file; F5: copy file to other panel (same drive)\r\n"
    .asciz "F6: rename; F7: create directory; F8: delete/ remove empty dir\r\n"
    .asciz "F10 or Esc: return to the MYSCREEN command shell\r\n\r\n"
copy_directory_notice:
    .asciz "Copying directories is not supported.\r\n"
cross_drive_notice:
    .asciz "F5 copies on one drive only; select a same-drive destination.\r\n"
api_error_text:
    .asciz "The MYSCREEN command request could not be processed.\r\n"

.section .data
left_path:
    .ascii "A:\\"
    .space VC_PATH_SIZE - 3, 0
right_path:
    .ascii "C:\\"
    .space VC_PATH_SIZE - 3, 0
active_panel: .byte 0
current_panel: .byte 0
panel_selected: .word 0, 0
panel_scroll: .word 0, 0
panel_total: .word 0, 0
panel_page_count: .word 0, 0
panel_error: .word 0, 0
entry_ptr: .word 0
path_write_ptr: .word 0
old_panel_scroll: .word 0
row_index: .word 0
ui_pos: .word 0
ui_target_pos: .word 0
row_end: .word 0
ui_attr: .byte 0x1F
ui_row: .byte 0
ui_col: .byte 0
border_row: .byte 0
command_row: .byte 22
source_drive: .byte 0
name_length: .byte 0
name_cancelled: .byte 0
new_name: .space 13, 0
command_buffer: .space 320, 0
entry_window: .space VC_PAGE_SIZE * VC_ENTRY_SIZE, 0
