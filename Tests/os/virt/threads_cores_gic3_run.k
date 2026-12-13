// sys::osthread with no OS on QEMU's virt board, aarch64 with a GICv3
// (gic-version=3): the distributor and the redistributor region from the
// device tree's arm,gic-v3 node, the CPU interface through its system
// registers. Every core gets its own timer interrupt and wake-up SGI. At 1,
// 2 and 4 cores, as threads_cores_run.k does with a GICv2.
// (../uefi/inputs/threads_cores_program.k, ../uefi/inputs/threads_cores.c)

// QUIET-NOT: error
// SPREAD1: cores spread: online 1, seen 1, work 3200000
// SPREAD2: cores spread: online 2, seen 2, work 3200000
// SPREAD4: cores spread: online 4, seen 4, work 3200000
// MUTEX4: cores mutex: taken 20000, sum 3049990000, counter 120000
// PREEMPT1: cores preempt: spinners ended 8
// PREEMPT2: cores preempt: spinners ended 8
// PREEMPT4: cores preempt: spinners ended 8
// CRASH: cores crash: crashed on a secondary core
// CRASH-NOT: crashed on a secondary core
// CRASH-NOT: main went on
// CRASH: status

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-aarch64, shell
// RUN: rm -rf %t.sys %t.*.elf
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../uefi/inputs/threads_cores_program.k %S/../uefi/inputs/threads_cores.c -DSPREAD --target=aarch64-unknown-none-elf --image=virt -o %t.spread.elf 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t.spread.elf --machine gic-version=3 --smp 1 --timeout 120 | %FileCheck %s --check-prefix=SPREAD1
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t.spread.elf --machine gic-version=3 --smp 2 --timeout 120 | %FileCheck %s --check-prefix=SPREAD2
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t.spread.elf --machine gic-version=3 --smp 4 --timeout 120 | %FileCheck %s --check-prefix=SPREAD4
// RUN: %kairo --sys-dir %t.sys %S/../uefi/inputs/threads_cores_program.k %S/../uefi/inputs/threads_cores.c -DMUTEX --target=aarch64-unknown-none-elf --image=virt -o %t.mutex.elf 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t.mutex.elf --machine gic-version=3 --smp 4 --timeout 120 | %FileCheck %s --check-prefix=MUTEX4
// RUN: %kairo --sys-dir %t.sys %S/../uefi/inputs/threads_cores_program.k %S/../uefi/inputs/threads_cores.c -DPREEMPT --target=aarch64-unknown-none-elf --image=virt -o %t.preempt.elf 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t.preempt.elf --machine gic-version=3 --smp 1 --timeout 120 | %FileCheck %s --check-prefix=PREEMPT1
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t.preempt.elf --machine gic-version=3 --smp 2 --timeout 120 | %FileCheck %s --check-prefix=PREEMPT2
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t.preempt.elf --machine gic-version=3 --smp 4 --timeout 120 | %FileCheck %s --check-prefix=PREEMPT4
// RUN: %kairo --sys-dir %t.sys %S/../uefi/inputs/threads_cores_program.k %S/../uefi/inputs/threads_cores.c -DCRASH --target=aarch64-unknown-none-elf --image=virt -o %t.crash.elf 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t.crash.elf --machine gic-version=3 --smp 4 --timeout 120 | %FileCheck %s --check-prefix=CRASH
