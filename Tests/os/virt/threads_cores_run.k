// sys::osthread with no OS on QEMU's virt board, aarch64 and riscv64: the
// scheduler starts every core the device tree lists (PSCI CPU_ON through the
// /psci node's conduit; SBI HSM's hart_start) and preempts each with its own
// timer (the generic timer through the GICv2; SBI's set_timer). At 1, 2 and 4
// cores: 32 threads spread over every core and do all the work; a mutex and
// a condition variable on sys::sync pass every item once; 8 threads that
// spin with no call end once a thread created after them sets their flag. A
// crash on a core other than the boot core reports once and powers off.
// (../uefi/inputs/threads_cores_program.k, ../uefi/inputs/threads_cores.c)

// QUIET-NOT: error
// SPREAD1: cores spread: online 1, seen 1, work 3200000
// SPREAD2: cores spread: online 2, seen 2, work 3200000
// SPREAD4: cores spread: online 4, seen 4, work 3200000
// MUTEX1: cores mutex: taken 20000, sum 3049990000, counter 120000
// MUTEX2: cores mutex: taken 20000, sum 3049990000, counter 120000
// MUTEX4: cores mutex: taken 20000, sum 3049990000, counter 120000
// PREEMPT1: cores preempt: spinners ended 8
// PREEMPT2: cores preempt: spinners ended 8
// PREEMPT4: cores preempt: spinners ended 8
// CRASH: cores crash: crashed on a secondary core
// CRASH-NOT: crashed on a secondary core
// CRASH-NOT: main went on
// CRASH: status

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-aarch64, qemu-system-riscv64, shell
// RUN: rm -rf %t.sys %t.*.elf
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../uefi/inputs/threads_cores_program.k %S/../uefi/inputs/threads_cores.c -DSPREAD --target=aarch64-unknown-none-elf --image=virt -o %t.a64.spread.elf 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t.a64.spread.elf --smp 1 --timeout 120 | %FileCheck %s --check-prefix=SPREAD1
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t.a64.spread.elf --smp 2 --timeout 120 | %FileCheck %s --check-prefix=SPREAD2
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t.a64.spread.elf --smp 4 --timeout 120 | %FileCheck %s --check-prefix=SPREAD4
// RUN: %kairo --sys-dir %t.sys %S/../uefi/inputs/threads_cores_program.k %S/../uefi/inputs/threads_cores.c -DMUTEX --target=aarch64-unknown-none-elf --image=virt -o %t.a64.mutex.elf 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t.a64.mutex.elf --smp 1 --timeout 120 | %FileCheck %s --check-prefix=MUTEX1
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t.a64.mutex.elf --smp 2 --timeout 120 | %FileCheck %s --check-prefix=MUTEX2
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t.a64.mutex.elf --smp 4 --timeout 120 | %FileCheck %s --check-prefix=MUTEX4
// RUN: %kairo --sys-dir %t.sys %S/../uefi/inputs/threads_cores_program.k %S/../uefi/inputs/threads_cores.c -DPREEMPT --target=aarch64-unknown-none-elf --image=virt -o %t.a64.preempt.elf 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t.a64.preempt.elf --smp 1 --timeout 120 | %FileCheck %s --check-prefix=PREEMPT1
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t.a64.preempt.elf --smp 2 --timeout 120 | %FileCheck %s --check-prefix=PREEMPT2
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t.a64.preempt.elf --smp 4 --timeout 120 | %FileCheck %s --check-prefix=PREEMPT4
// RUN: %kairo --sys-dir %t.sys %S/../uefi/inputs/threads_cores_program.k %S/../uefi/inputs/threads_cores.c -DCRASH --target=aarch64-unknown-none-elf --image=virt -o %t.a64.crash.elf 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t.a64.crash.elf --smp 2 --timeout 120 | %FileCheck %s --check-prefix=CRASH
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t.a64.crash.elf --smp 4 --timeout 120 | %FileCheck %s --check-prefix=CRASH
// RUN: %kairo --sys-dir %t.sys %S/../uefi/inputs/threads_cores_program.k %S/../uefi/inputs/threads_cores.c -DSPREAD --target=riscv64-unknown-none-elf --image=virt -o %t.rv64.spread.elf 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: python3 %S/inputs/qemu_virt.py riscv64 %t.rv64.spread.elf --smp 1 --timeout 120 | %FileCheck %s --check-prefix=SPREAD1
// RUN: python3 %S/inputs/qemu_virt.py riscv64 %t.rv64.spread.elf --smp 2 --timeout 120 | %FileCheck %s --check-prefix=SPREAD2
// RUN: python3 %S/inputs/qemu_virt.py riscv64 %t.rv64.spread.elf --smp 4 --timeout 120 | %FileCheck %s --check-prefix=SPREAD4
// RUN: %kairo --sys-dir %t.sys %S/../uefi/inputs/threads_cores_program.k %S/../uefi/inputs/threads_cores.c -DMUTEX --target=riscv64-unknown-none-elf --image=virt -o %t.rv64.mutex.elf 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: python3 %S/inputs/qemu_virt.py riscv64 %t.rv64.mutex.elf --smp 1 --timeout 120 | %FileCheck %s --check-prefix=MUTEX1
// RUN: python3 %S/inputs/qemu_virt.py riscv64 %t.rv64.mutex.elf --smp 2 --timeout 120 | %FileCheck %s --check-prefix=MUTEX2
// RUN: python3 %S/inputs/qemu_virt.py riscv64 %t.rv64.mutex.elf --smp 4 --timeout 120 | %FileCheck %s --check-prefix=MUTEX4
// RUN: %kairo --sys-dir %t.sys %S/../uefi/inputs/threads_cores_program.k %S/../uefi/inputs/threads_cores.c -DPREEMPT --target=riscv64-unknown-none-elf --image=virt -o %t.rv64.preempt.elf 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: python3 %S/inputs/qemu_virt.py riscv64 %t.rv64.preempt.elf --smp 1 --timeout 120 | %FileCheck %s --check-prefix=PREEMPT1
// RUN: python3 %S/inputs/qemu_virt.py riscv64 %t.rv64.preempt.elf --smp 2 --timeout 120 | %FileCheck %s --check-prefix=PREEMPT2
// RUN: python3 %S/inputs/qemu_virt.py riscv64 %t.rv64.preempt.elf --smp 4 --timeout 120 | %FileCheck %s --check-prefix=PREEMPT4
// RUN: %kairo --sys-dir %t.sys %S/../uefi/inputs/threads_cores_program.k %S/../uefi/inputs/threads_cores.c -DCRASH --target=riscv64-unknown-none-elf --image=virt -o %t.rv64.crash.elf 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: python3 %S/inputs/qemu_virt.py riscv64 %t.rv64.crash.elf --smp 2 --timeout 120 | %FileCheck %s --check-prefix=CRASH
// RUN: python3 %S/inputs/qemu_virt.py riscv64 %t.rv64.crash.elf --smp 4 --timeout 120 | %FileCheck %s --check-prefix=CRASH
