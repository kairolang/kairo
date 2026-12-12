// Keyboard input in 64-bit code on a legacy BIOS: the program of
// input_run.k built as an x86_64 Multiboot kernel, which QEMU's loader
// starts through its 32-bit entry that enters long mode; keys typed on
// COM1 and pressed on the PS/2 controller, with input_run.k's checks.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86, shell
// RUN: rm -rf %t.sys %t.elf
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/input_run.k --target=x86_64-unknown-none-elf --image=multiboot2 -o %t.elf
// RUN: python3 %S/../../os/legacy/inputs/qemu_kernel.py %t.elf --x86_64 --send "cooked> " 'ab\x7fc\r' --send "raw> " 'x\r\x1b[A' --until "input done" | %FileCheck %S/input_run.k
// RUN: python3 %S/../../os/legacy/inputs/qemu_kernel.py %t.elf --x86_64 --send "cooked> " '\x01csendkey a\nsendkey b\nsendkey backspace\nsendkey shift-c\nsendkey ret\n\x01c' --send "raw> " '\x01csendkey x\nsendkey ret\nsendkey up\n\x01c' --until "input done" | %FileCheck %S/input_run.k --check-prefix=PS2
