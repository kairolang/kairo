// The console of a legacy BIOS machine in protected mode under threads
// (inputs/tty_threads.k): three threads write 150 lines each, a line to a
// call. The screen's cursor and the serial port are one device each, so a
// write must not be cut into by another thread's: the host counts the serial
// lines that came out whole, and the program checks every row of the text
// buffer. One core and two.

// CHECK: tty threads: every row a whole line
// CHECK-NEXT: tty threads done

// WHOLE: 450

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-system-x86
// RUN: rm -rf %t.sys %t.elf %t.out
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/tty_threads.k --target=i686-unknown-none-elf --image=multiboot2 -o %t.elf
// RUN: python3 %S/../../os/legacy/inputs/qemu_kernel.py %t.elf --smp 1 --until "tty threads done" --timeout 90 > %t.out
// RUN: FileCheck %s --input-file=%t.out
// RUN: grep -c -E '^T[123] [0-9]{3} [.]{48}$' %t.out | FileCheck --check-prefix=WHOLE %s
// RUN: python3 %S/../../os/legacy/inputs/qemu_kernel.py %t.elf --smp 2 --until "tty threads done" --timeout 90 > %t.out
// RUN: FileCheck %s --input-file=%t.out
// RUN: grep -c -E '^T[123] [0-9]{3} [.]{48}$' %t.out | FileCheck --check-prefix=WHOLE %s
