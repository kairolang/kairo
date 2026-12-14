// A `thread` global on the main thread of a program with no OS: the start
// code gives the main thread its thread-local block and points the thread
// register at it (a GDT descriptor GS selects on i686, the FS base on
// x86_64) before the static constructors run (inputs/tls_program.k). The
// x86_64 image is flat, started by a Multiboot stage that enters long mode
// (inputs/long_stage.c); a flat image is cut from the ELF the link writes,
// so its TP-relative offsets are resolved.

// CHECK: tls main: counter 42, zeroed 84, label per-thread ok

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86
// RUN: rm -f %t.i686 %t.stage %t.x64
// RUN: %kairo %S/inputs/tls_program.k --target=i686-unknown-none-elf --image=multiboot2 -o %t.i686
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --until "thread ok" | %FileCheck %s
// RUN: %kairo %S/inputs/long_stage.c --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --image=multiboot2 --entry stage_main -o %t.stage
// RUN: %kairo %S/inputs/tls_program.k --target=x86_64-unknown-none-elf --image=flat --image-base 0x400000 -o %t.x64
// RUN: python3 %S/inputs/qemu_kernel.py %t.stage --initrd %t.x64 --x86_64 --until "thread ok" | %FileCheck %s
