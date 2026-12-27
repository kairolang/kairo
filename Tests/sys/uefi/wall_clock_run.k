// The date under UEFI comes from the firmware's GetTime: read once, on from
// there by the counter. A clock at an old date lost its battery, and the date
// is not known. GetTime is a runtime service, so a first reading after
// ExitBootServices is right too, also by two threads together.
// (../legacy/inputs/wall_clock.k)

// CHECK:      date: right
// CHECK-NEXT: goes on: true
// CHECK-NEXT: wall_ns: true
// CHECK-NEXT: at -300: right
// CHECK-NEXT: at 60: right
// CHECK-NEXT: wall clock done

// OLD:      date: not known
// OLD-NEXT: at -300: not known
// OLD-NEXT: at 60: not known
// OLD-NEXT: wall clock done

// PAIR:      two threads: right and right, together true
// PAIR-NEXT: date: right

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-uefi
// RUN: rm -rf %t.sys %t.efi %t.ebs.efi %t.pair.efi %t.aa64.efi %t.aa64ebs.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/wall_clock.k --target=x86_64-unknown-uefi -o %t.efi
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/wall_clock.k -DEBS --target=x86_64-unknown-uefi -o %t.ebs.efi
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/wall_clock.k -DEBS -DTHREADS --target=x86_64-unknown-uefi -o %t.pair.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --until "wall clock done" "--qemu=-rtc base=2027-03-04T05:06:07" | %FileCheck %s %}
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --until "wall clock done" "--qemu=-rtc base=2001-02-03T04:05:06" | %FileCheck %s --check-prefix=OLD %}
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.ebs.efi --until "wall clock done" "--qemu=-rtc base=2027-03-04T05:06:07" | %FileCheck %s %}
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.pair.efi --until "wall clock done" "--qemu=-smp 2 -rtc base=2027-03-04T05:06:07" | %FileCheck %s --check-prefix=PAIR %}
// RUN: %if sysroot-aarch64-uefi %{ %kairo --sys-dir %t.sys %S/../legacy/inputs/wall_clock.k --target=aarch64-unknown-uefi -o %t.aa64.efi %}
// RUN: %if sysroot-aarch64-uefi && uefi-run-aarch64 %{ %uefi_run aarch64 %t.aa64.efi --until "wall clock done" "--qemu=-rtc base=2027-03-04T05:06:07" | %FileCheck %s %}
// RUN: %if sysroot-aarch64-uefi %{ %kairo --sys-dir %t.sys %S/../legacy/inputs/wall_clock.k -DEBS --target=aarch64-unknown-uefi -o %t.aa64ebs.efi %}
// RUN: %if sysroot-aarch64-uefi && uefi-run-aarch64 %{ %uefi_run aarch64 %t.aa64ebs.efi --until "wall clock done" "--qemu=-rtc base=2027-03-04T05:06:07" | %FileCheck %s %}
