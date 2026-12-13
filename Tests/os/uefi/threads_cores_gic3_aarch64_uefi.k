// sys::osthread on aarch64 UEFI after ExitBootServices with a GICv3 (QEMU's
// virt board, gic-version=3): the distributor and each core's redistributor
// from ACPI's MADT, the CPU interface through its system registers. Every
// core gets its own timer interrupt and wake-up SGI, so an idle core waits
// in wfi and 8 threads that spin with no call in their loop are preempted on
// every core. At 1, 2 and 4 cores, as threads_cores_aarch64_uefi.k does
// with a GICv2. (inputs/threads_cores_program.k, inputs/threads_cores.c)

// SPREAD1: cores spread: online 1, seen 1, work 3200000
// SPREAD2: cores spread: online 2, seen 2, work 3200000
// SPREAD4: cores spread: online 4, seen 4, work 3200000
// MUTEX4: cores mutex: taken 20000, sum 3049990000, counter 120000
// PREEMPT1: cores preempt: spinners ended 8
// PREEMPT2: cores preempt: spinners ended 8
// PREEMPT4: cores preempt: spinners ended 8
// CRASH: cores: boot services gone, status 0
// CRASH: cores crash: crashed on a secondary core
// CRASH-NOT: main went on

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-aarch64-uefi, uefi-run-aarch64, shell
// RUN: rm -rf %t.sys %t.*.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_cores_program.k %S/inputs/threads_cores.c -DSPREAD --target=aarch64-unknown-uefi -o %t.spread.efi
// RUN: %uefi_run aarch64 %t.spread.efi '--qemu=-machine gic-version=3 -smp 1' --until "cores: done" --timeout 120 | %FileCheck %s --check-prefix=SPREAD1
// RUN: %uefi_run aarch64 %t.spread.efi '--qemu=-machine gic-version=3 -smp 2' --until "cores: done" --timeout 120 | %FileCheck %s --check-prefix=SPREAD2
// RUN: %uefi_run aarch64 %t.spread.efi '--qemu=-machine gic-version=3 -smp 4' --until "cores: done" --timeout 120 | %FileCheck %s --check-prefix=SPREAD4
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_cores_program.k %S/inputs/threads_cores.c -DMUTEX --target=aarch64-unknown-uefi -o %t.mutex.efi
// RUN: %uefi_run aarch64 %t.mutex.efi '--qemu=-machine gic-version=3 -smp 4' --until "cores: done" --timeout 120 | %FileCheck %s --check-prefix=MUTEX4
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_cores_program.k %S/inputs/threads_cores.c -DPREEMPT --target=aarch64-unknown-uefi -o %t.preempt.efi
// RUN: %uefi_run aarch64 %t.preempt.efi '--qemu=-machine gic-version=3 -smp 1' --until "cores: done" --timeout 120 | %FileCheck %s --check-prefix=PREEMPT1
// RUN: %uefi_run aarch64 %t.preempt.efi '--qemu=-machine gic-version=3 -smp 2' --until "cores: done" --timeout 120 | %FileCheck %s --check-prefix=PREEMPT2
// RUN: %uefi_run aarch64 %t.preempt.efi '--qemu=-machine gic-version=3 -smp 4' --until "cores: done" --timeout 120 | %FileCheck %s --check-prefix=PREEMPT4
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_cores_program.k %S/inputs/threads_cores.c -DCRASH --target=aarch64-unknown-uefi -o %t.crash.efi
// RUN: %uefi_run aarch64 %t.crash.efi '--qemu=-machine gic-version=3 -smp 4' --until "secondary core" --timeout 120 | %FileCheck %s --check-prefix=CRASH
