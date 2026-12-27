/* a layout of the program's own for 16-bit code: the statics first, below
   64 KiB, then the code */
SECTIONS {
  . = 0x1000;
  .data : { *(.rodata .rodata.* .data .data.*) }
  .init_array : {
    __init_array_start = .;
    KEEP(*(SORT_BY_INIT_PRIORITY(.init_array.*))) KEEP(*(.init_array))
    __init_array_end = .;
  }
  __kairo_panic_sites : { KEEP(*(__kairo_panic_sites)) }
  .tdata : { *(.tdata .tdata.*) }
  .tbss : { *(.tbss .tbss.*) }
  .bss : { *(.bss .bss.*) }
  .text : { *(.text .text.*) }
  _end = .;
  /DISCARD/ : { *(.note*) *(.comment*) *(.eh_frame*) }
}
