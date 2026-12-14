// The two ends of a program with threads on x86 with no OS: a thread that
// joins itself stops the program with the hosted message, and when main
// returns while detached threads still run, every thread stops (none
// reports 100 ms after main said it returns). (inputs/threads_program.k)

// SELF: sys::osthread: join failed: the thread is the caller, or was joined or detached already
// DET: threads detached: main returns
// DET-NEXT: threads: done
// DET-NOT: after main returned

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86, shell
// RUN: rm -rf %t.sys %t.self %t.det %t.stage %t.x64
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_program.k -DJOINSELF --target=i686-unknown-none-elf --image=multiboot2 -o %t.self
// RUN: python3 %S/inputs/qemu_kernel.py %t.self --until "already" | %FileCheck %s --check-prefix=SELF
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_program.k -DDETACHED --target=i686-unknown-none-elf --image=multiboot2 -o %t.det
// RUN: { python3 %S/inputs/qemu_kernel.py %t.det --until "after main returned" --timeout 5 || true; } | %FileCheck %s --check-prefix=DET
// RUN: %kairo %S/inputs/long_stage.c --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --image=multiboot2 --entry stage_main -o %t.stage
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_program.k -DDETACHED --target=x86_64-unknown-none-elf --image=flat --image-base 0x400000 -o %t.x64
// RUN: { python3 %S/inputs/qemu_kernel.py %t.stage --initrd %t.x64 --x86_64 --until "after main returned" --timeout 5 || true; } | %FileCheck %s --check-prefix=DET
