// sys::osthread on x86 with no OS, i686 and x86_64: a core that arrives after
// the scheduler's start stopped waiting for it joins, and a program that
// waits for it goes on. The library is built with OS_LATE_CORES_MS, which
// holds every started core back 5 seconds where the start waits 100 ms: the
// first thread is created with the boot core alone online, then threads run
// on all four. The page the cores start from is the program's again once
// they are online: it holds what the program put there. A crash while the
// cores are on their way reports once.
// (../uefi/inputs/threads_late_program.k, inputs/threads_late_page.c)

// JOIN: late: 1 online after the start
// JOIN-NEXT: late: threads ran on 4 cores, 4 online
// JOIN-NEXT: late: page kept 1024
// JOIN-NEXT: late: done
// CRASH: late: 1 online after the start
// CRASH-NEXT: late: crashed with cores on their way
// CRASH-NOT: late:

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86, shell
// RUN: rm -rf %t.sys %t.os %t.i686 %t.crash %t.stage %t.x64 && cp -r %S/../../../Lib/os %t.os
// RUN: { echo "#define OS_LATE_CORES_MS 5000"; cat %S/../../../Lib/os/include/thread_rt.c; } > %t.os/include/thread_rt.c
// RUN: python3 %S/../../../Scripts/gen.py sys gen --out %t.sys
// RUN: %kairo --os-dir %t.os --sys-dir %t.sys %S/../uefi/inputs/threads_late_program.k %S/../uefi/inputs/threads_cores.c %S/inputs/threads_late_page.c -DJOIN -DPAGE --target=i686-unknown-none-elf --image=multiboot2 -o %t.i686
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --smp 4 --until "late: done" | %FileCheck %s --check-prefix=JOIN
// RUN: %kairo --os-dir %t.os --sys-dir %t.sys %S/../uefi/inputs/threads_late_program.k %S/../uefi/inputs/threads_cores.c -DCRASH --target=i686-unknown-none-elf --image=multiboot2 -o %t.crash
// RUN: python3 %S/inputs/qemu_kernel.py %t.crash --smp 4 --until "on their way" | %FileCheck %s --check-prefix=CRASH
// RUN: %kairo %S/inputs/long_stage.c --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --image=multiboot2 --entry stage_main -o %t.stage
// RUN: %kairo --os-dir %t.os --sys-dir %t.sys %S/../uefi/inputs/threads_late_program.k %S/../uefi/inputs/threads_cores.c %S/inputs/threads_late_page.c -DJOIN -DPAGE --target=x86_64-unknown-none-elf --image=flat --image-base 0x400000 -o %t.x64
// RUN: python3 %S/inputs/qemu_kernel.py %t.stage --initrd %t.x64 --x86_64 --smp 4 --until "late: done" | %FileCheck %s --check-prefix=JOIN
