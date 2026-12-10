.intel_syntax noprefix
.code16
.section .text
.global _start

# Minimal DOS-style COM demo. MYSCREEN implements INT 21h/AH=09h for
# '$'-terminated console output and AH=4Ch to return to the shell.
_start:
    mov dx, OFFSET FLAT:hello_text
    mov ah, 0x09
    int 0x21
    mov ax, 0x4C00
    int 0x21

hello_text:
    .asciz "Hello from MYSCREEN COM!\r\n$"
