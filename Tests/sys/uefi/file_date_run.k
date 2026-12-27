// A file the firmware dates has the wall clock's date, with and without a
// stated zone: FAT holds the clock's local time, and no zone.
// (../legacy_fs/inputs/file_date.k)

// CHECK:      /utc.txt: the wall clock's time
// CHECK-NEXT: /west.txt: the wall clock's time
// CHECK-NEXT: read as UTC: -5 h
// CHECK-NEXT: set at 330: 1804136766
// CHECK-NEXT: read as UTC: 19800 s
// CHECK-NEXT: file date done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-uefi
// RUN: rm -rf %t.sys %t.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../legacy_fs/inputs/file_date.k --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --scratch --until "file date done" "--qemu=-rtc base=2027-03-04T05:06:07" | %FileCheck %s %}
