// Threads on UEFI x86 before ExitBootServices: a lent core that is in the
// image is waited for before the image is given back, which the firmware may
// unload after that, and none stays on its loan over ExitBootServices. The
// library's copy holds the core (OS_LATE_CORES_MS) in the image; with REFUSED
// it also enters only once the boot core gave up on it, and with GAP it is
// held a second time, when it is ONLINE and has no thread yet.
// (inputs/threads_late_lent_program.k, inputs/threads_late_lent.c)

// IMAGE: lent: 0 cores in the image
// IMAGE-NEXT: lent: done
// LOAN: lent: 0 cores kept
// LOAN-NEXT: lent: done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi, uefi-run-x86_64, shell
// RUN: rm -rf %t.sys %t.os %t.*.efi && cp -r %S/../../../Lib/os %t.os
// RUN: python3 %S/../../../Scripts/gen.py sys gen --out %t.sys
// RUN: { echo "#define OS_LATE_CORES_MS 6000"; cat %S/../../../Lib/os/include/thread_rt.c %S/inputs/threads_late_lent.c; } > %t.os/include/thread_rt.c
// RUN: %kairo --os-dir %t.os --sys-dir %t.sys %S/inputs/threads_late_lent_program.k -DIN --target=x86_64-unknown-uefi -o %t.in.efi
// RUN: %uefi_run x86_64 %t.in.efi '--qemu=-smp 2' --until "lent: done" --timeout 90 | %FileCheck %s --check-prefix=IMAGE
// RUN: sed 's/^    __atomic_store_n(&c->entered, 1, .*/    while (c->state == OS_CORE_STARTING) { os_delay_us(100); }\n&/' %S/../../../Lib/os/include/thread_rt.c > %t.refused.c
// RUN: not cmp -s %S/../../../Lib/os/include/thread_rt.c %t.refused.c
// RUN: { echo "#define OS_LATE_CORES_MS 6000"; cat %t.refused.c %S/inputs/threads_late_lent.c; } > %t.os/include/thread_rt.c
// RUN: %kairo --os-dir %t.os --sys-dir %t.sys %S/inputs/threads_late_lent_program.k -DREFUSED --target=x86_64-unknown-uefi -o %t.refused.efi
// RUN: %uefi_run x86_64 %t.refused.efi '--qemu=-smp 2' --until "lent: done" --timeout 90 | %FileCheck %s --check-prefix=IMAGE
// RUN: sed 's/^    os_ctx_switch(&c->fw_sp, c->idle->sp);/    os_core_hold();\n&/' %S/../../../Lib/os/include/thread_rt.c > %t.gap.c
// RUN: not cmp -s %S/../../../Lib/os/include/thread_rt.c %t.gap.c
// RUN: { echo "#define OS_LATE_CORES_MS 3000"; cat %t.gap.c %S/inputs/threads_late_lent.c; } > %t.os/include/thread_rt.c
// RUN: %kairo --os-dir %t.os --sys-dir %t.sys %S/inputs/threads_late_lent_program.k -DGAP --target=x86_64-unknown-uefi -o %t.gap.efi
// RUN: %uefi_run x86_64 %t.gap.efi '--qemu=-smp 2' --until "lent: done" --timeout 90 | %FileCheck %s --check-prefix=LOAN
