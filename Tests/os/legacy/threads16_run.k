// sys::osthread in a 16-bit BIOS program on one core: the BIOS's 18.2 Hz
// timer, chained, preempts the threads; sys::sync's wait and wake, sleeps,
// thread-local storage and a crash on a thread other than main (exactly one
// report) work as on 32-bit x86. Thread stacks lie under 64 KiB, the
// smallest 1 KiB, at least 10 of them in a program of this size; BIOS
// calls from threads run one at a time; a stack's canary catches an
// overflow. A processor with no x2APIC runs every thread
// on the boot core whatever the machine has. QEMU runs on KVM where the
// host has it, which enforces real mode's segment limits.
// (inputs/threads_program.k, inputs/threads16_program.k)

// JOIN: threads join: sum 42, main id 1
// PRE: threads preempt: the spinner ended, counter 1
// TLS: threads tls: 1701 1702 1703, main 1
// WAKE: threads wake: 2000 turns, timed wait false after 5 ms true, sleep 10 ms true
// SLEEPY: threads sleepy: the sleeper woke while main yielded true
// RATE: threads rate: plausible true, slept, flag 1
// CRASH: crash 1: 10 11 12
// CRASH-SAME: 1298 1299
// CRASH-NOT: crash 2
// SPREAD: t16 spread: cores 1, work 1200000, sleeps 24
// BIOS: t16 bios: cores 1, calls 2400, wrong 0
// OVER: kairo: stack overflow on thread 2
// MANY: t16 many: {{[1-3][0-9]}} all ran
// EXIT: t16 exit: differs at -1, ticks move true

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86, shell
// RUN: rm -rf %t.sys %t.s1 %t.join %t.pre %t.tls %t.wake %t.sleepy %t.rate %t.crash %t.spread %t.bios %t.over %t.many %t.exit
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo %S/inputs/stage1_big.k --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=boot-sector -o %t.s1
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_program.k -DJOIN --target=i686-unknown-none-code16 -Oz --image=flat -o %t.join
// RUN: python3 %S/inputs/qemu_boot.py %S/inputs/kvm/qemu-system-i386 %t.disk %t.s1 %t.join@1 --until "threads: done" | %FileCheck %s --check-prefix=JOIN
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_program.k -DPREEMPT --target=i686-unknown-none-code16 -Oz --image=flat -o %t.pre
// RUN: python3 %S/inputs/qemu_boot.py %S/inputs/kvm/qemu-system-i386 %t.disk %t.s1 %t.pre@1 --until "threads: done" | %FileCheck %s --check-prefix=PRE
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_program.k -DTLS --target=i686-unknown-none-code16 -Oz --image=flat -o %t.tls
// RUN: python3 %S/inputs/qemu_boot.py %S/inputs/kvm/qemu-system-i386 %t.disk %t.s1 %t.tls@1 --until "threads: done" | %FileCheck %s --check-prefix=TLS
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_program.k -DWAKE --target=i686-unknown-none-code16 -Oz --image=flat -o %t.wake
// RUN: python3 %S/inputs/qemu_boot.py %S/inputs/kvm/qemu-system-i386 %t.disk %t.s1 %t.wake@1 --until "threads: done" | %FileCheck %s --check-prefix=WAKE
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_program.k -DSLEEPY --target=i686-unknown-none-code16 -Oz --image=flat -o %t.sleepy
// RUN: python3 %S/inputs/qemu_boot.py %S/inputs/kvm/qemu-system-i386 %t.disk %t.s1 %t.sleepy@1 --until "threads: done" | %FileCheck %s --check-prefix=SLEEPY
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_program.k -DRATE --target=i686-unknown-none-code16 -Oz --image=flat -o %t.rate
// RUN: python3 %S/inputs/qemu_boot.py %S/inputs/kvm/qemu-system-i386 %t.disk %t.s1 %t.rate@1 --until "threads: done" | %FileCheck %s --check-prefix=RATE
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_program.k -DCRASH2 --target=i686-unknown-none-code16 -Oz --image=flat -o %t.crash
// RUN: python3 %S/inputs/qemu_boot.py %S/inputs/kvm/qemu-system-i386 %t.disk %t.s1 %t.crash@1 --until "1299" | %FileCheck %s --check-prefix=CRASH
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads16_program.k %S/inputs/threads_smp.c -DSPREAD --target=i686-unknown-none-code16 -Oz --image=flat -o %t.spread
// RUN: python3 %S/inputs/qemu_boot.py %S/inputs/kvm/qemu-system-i386 %t.disk %t.s1 %t.spread@1 --until "t16: done" | %FileCheck %s --check-prefix=SPREAD
// RUN: python3 %S/inputs/qemu_boot.py %S/inputs/kvm/qemu-system-i386 %t.disk %t.s1 %t.spread@1 --smp 4 --cpu max,-x2apic --until "t16: done" | %FileCheck %s --check-prefix=SPREAD
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads16_program.k %S/inputs/threads_smp.c -DBIOS --target=i686-unknown-none-code16 -Oz --image=flat -o %t.bios
// RUN: python3 %S/inputs/qemu_boot.py %S/inputs/kvm/qemu-system-i386 %t.disk %t.s1 %t.bios@1 --until "t16: done" | %FileCheck %s --check-prefix=BIOS
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads16_program.k %S/inputs/threads_smp.c -DOVERFLOW --target=i686-unknown-none-code16 -Oz --image=flat -o %t.over
// RUN: python3 %S/inputs/qemu_boot.py %S/inputs/kvm/qemu-system-i386 %t.disk %t.s1 %t.over@1 --until "thread 2" | %FileCheck %s --check-prefix=OVER
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads16_program.k %S/inputs/threads_smp.c -DMANY --target=i686-unknown-none-code16 -Oz --image=flat -o %t.many
// RUN: python3 %S/inputs/qemu_boot.py %S/inputs/kvm/qemu-system-i386 %t.disk %t.s1 %t.many@1 --until "t16: done" | %FileCheck %s --check-prefix=MANY
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads16_program.k %S/inputs/threads_smp.c %S/inputs/threads16_state.c -DEXIT --target=i686-unknown-none-code16 -Oz --image=flat -o %t.exit
// RUN: python3 %S/inputs/qemu_boot.py %S/inputs/kvm/qemu-system-i386 %t.disk %t.s1 %t.exit@1 --until "t16: done" | %FileCheck %s --check-prefix=EXIT
