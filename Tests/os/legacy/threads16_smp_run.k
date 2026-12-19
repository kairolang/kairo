// sys::osthread in a 16-bit BIOS program on every core of a machine whose
// processor has an x2APIC: the scheduler reaches the local APIC through
// MSRs, which real mode has, and starts the other cores by INIT-SIPI at a
// real-mode trampoline. Threads on the smallest stack run on every core; a
// BIOS call made on any core runs on the boot core, one at a time; wait and
// wake pass between cores; at the end the IVT and the boot core's local
// APIC (back in xAPIC mode) are the BIOS's again; a crash on a core other
// than the boot core runs the program's @handler(crash) once, with the
// other cores stopped.
// (inputs/threads16_program.k, inputs/threads_program.k,
// inputs/threads_smp_crash.k)

// C2: t16 spread: cores 2, work 1200000, sleeps 24
// C4: t16 spread: cores 4, work 1200000, sleeps 24
// BIOS: t16 bios: cores {{[2-4]}}, calls 2400, wrong 0
// WAKE: threads wake: 2000 turns, timed wait false after 5 ms true, sleep 10 ms true
// CRASH: smp crash: handler entered
// CRASH-NEXT: smp crash: on a secondary core
// CRASH-NEXT: smp crash: others stopped
// CRASH-NEXT: smp crash: one report end
// EXIT: t16 exit: differs at -1, ticks move true

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86, shell
// RUN: rm -rf %t.sys %t.s1 %t.spread %t.bios %t.wake %t.crash %t.exit
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo %S/inputs/stage1_big.k --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=boot-sector -o %t.s1
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads16_program.k %S/inputs/threads_smp.c -DSPREAD --target=i686-unknown-none-code16 -Oz --image=flat -o %t.spread
// RUN: python3 %S/inputs/qemu_boot.py %S/inputs/kvm/qemu-system-i386 %t.disk %t.s1 %t.spread@1 --smp 2 --cpu max,+x2apic --until "t16: done" | %FileCheck %s --check-prefix=C2
// RUN: python3 %S/inputs/qemu_boot.py %S/inputs/kvm/qemu-system-i386 %t.disk %t.s1 %t.spread@1 --smp 4 --cpu max,+x2apic --until "t16: done" | %FileCheck %s --check-prefix=C4
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads16_program.k %S/inputs/threads_smp.c -DBIOS --target=i686-unknown-none-code16 -Oz --image=flat -o %t.bios
// RUN: python3 %S/inputs/qemu_boot.py %S/inputs/kvm/qemu-system-i386 %t.disk %t.s1 %t.bios@1 --smp 4 --cpu max,+x2apic --until "t16: done" | %FileCheck %s --check-prefix=BIOS
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_program.k -DWAKE --target=i686-unknown-none-code16 -Oz --image=flat -o %t.wake
// RUN: python3 %S/inputs/qemu_boot.py %S/inputs/kvm/qemu-system-i386 %t.disk %t.s1 %t.wake@1 --smp 4 --cpu max,+x2apic --until "threads: done" | %FileCheck %s --check-prefix=WAKE
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_smp_crash.k %S/inputs/threads_smp.c --target=i686-unknown-none-code16 -Oz --image=flat -o %t.crash
// RUN: python3 %S/inputs/qemu_boot.py %S/inputs/kvm/qemu-system-i386 %t.disk %t.s1 %t.crash@1 --smp 4 --cpu max,+x2apic --until "end" | %FileCheck %s --check-prefix=CRASH
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads16_program.k %S/inputs/threads_smp.c %S/inputs/threads16_state.c -DEXIT --target=i686-unknown-none-code16 -Oz --image=flat -o %t.exit
// RUN: python3 %S/inputs/qemu_boot.py %S/inputs/kvm/qemu-system-i386 %t.disk %t.s1 %t.exit@1 --smp 4 --cpu max,+x2apic --until "t16: done" | %FileCheck %s --check-prefix=EXIT
