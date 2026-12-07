OUTPUT_FORMAT(binary)
ENTRY(_start)
SECTIONS
{
    . = 0x0100;
    .text : { *(.text*) *(.rodata*) }
    .data : { *(.data*) }
    /DISCARD/ : { *(.comment*) *(.note*) *(.eh_frame*) }
}
