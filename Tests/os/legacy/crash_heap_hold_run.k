// A crash while another thread holds the StaticHeap lock, stopped inside
// the heap, on x86 with no OS. The crash owner's report or handler may need
// pages, and the lock's holder never runs again: the owner tries the lock for
// 10 ms, then keeps it, so the @handler(crash)'s request for memory is served
// instead of waiting for good. The holder stops in the heap's grow hook,
// which StaticHeap calls with its lock held. (inputs/crash_heap_hold.k,
// inputs/crash_heap_hold.c)

// CHECK: heap crash: holder stopped inside the heap
// CHECK-NEXT: heap crash: handler entered
// CHECK-NEXT: heap crash: owner got pages
// CHECK-NEXT: heap crash: end

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86, shell
// RUN: rm -rf %t.sys %t.i686 %t.stage %t.x64
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/crash_heap_hold.k %S/inputs/crash_heap_hold.c --target=i686-unknown-none-elf --image=multiboot2 -o %t.i686
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --until "end" --timeout 60 | %FileCheck %s
// RUN: %kairo %S/inputs/long_stage.c --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --image=multiboot2 --entry stage_main -o %t.stage
// RUN: %kairo --sys-dir %t.sys %S/inputs/crash_heap_hold.k %S/inputs/crash_heap_hold.c --target=x86_64-unknown-none-elf --image=flat --image-base 0x400000 -o %t.x64
// RUN: python3 %S/inputs/qemu_kernel.py %t.stage --initrd %t.x64 --x86_64 --until "end" --timeout 60 | %FileCheck %s
