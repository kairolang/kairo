// A crash before the runtime's thread register is set: the main thread's
// thread-local block does not fit in the machine's memory, so the start
// code crashes while it makes it. The crash gate names its owner without a
// thread-local then, and the report is written. (inputs/tls_too_big.k)

// CHECK: kairo: out of memory for the main thread's thread-local storage
// CHECK-NOT: main ran

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86, shell
// RUN: rm -rf %t.i686 %t.stage %t.x64
// RUN: %kairo %S/inputs/tls_too_big.k --target=i686-unknown-none-elf --image=multiboot2 -o %t.i686
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --memory 32 --until "storage" --timeout 20 | %FileCheck %s
// RUN: %kairo %S/inputs/long_stage.c --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --image=multiboot2 --entry stage_main -o %t.stage
// RUN: %kairo %S/inputs/tls_too_big.k --target=x86_64-unknown-none-elf --image=flat --image-base 0x400000 -o %t.x64
// RUN: python3 %S/inputs/qemu_kernel.py %t.stage --initrd %t.x64 --x86_64 --memory 32 --until "storage" --timeout 20 | %FileCheck %s
