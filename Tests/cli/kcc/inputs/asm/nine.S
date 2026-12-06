#ifndef VAL
#define VAL 9
#endif
    .text
    .globl asm_nine
#ifdef __ELF__
    .type asm_nine,@function
#endif
asm_nine:
    movl $VAL, %eax
    ret
