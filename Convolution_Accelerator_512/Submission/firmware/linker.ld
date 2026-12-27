ENTRY(_start)
MEMORY { ram (rwx) : ORIGIN = 0x00000000, LENGTH = 64K }
SECTIONS {
    . = ORIGIN(ram);
    .text : ALIGN(4) { KEEP(*(.text.start)) *(.text*) *(.rodata*) } > ram
    .data : ALIGN(4) { *(.sdata*) *(.data*) } > ram
    .bss (NOLOAD) : ALIGN(4) {
        __bss_start = .;
        *(.sbss*) *(.bss*) *(COMMON)
        . = ALIGN(4);
        __bss_end = .;
    } > ram
    __stack_top = ORIGIN(ram) + LENGTH(ram);
    ASSERT(__bss_end <= __stack_top - 4096, "Firmware exceeds RAM/stack budget")
}
