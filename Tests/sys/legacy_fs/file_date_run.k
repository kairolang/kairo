// A file written on a BIOS machine has the wall clock's date, with and
// without a stated zone, and FAT holds the clock's local time. A date that
// is not known is FAT's first, 1980-01-01. (inputs/file_date.k)

// CHECK:      /utc.txt: the wall clock's time
// CHECK-NEXT: /west.txt: the wall clock's time
// CHECK-NEXT: read as UTC: -5 h
// CHECK-NEXT: set at 330: 1804136766
// CHECK-NEXT: read as UTC: 19800 s
// CHECK-NEXT: file date done

// OLD:      no date: written at 315532800
// OLD-NEXT: file date done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-system-x86
// RUN: rm -rf %t.sys %t.elf %t.v16 %t.d16
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/file_date.k --target=i686-unknown-none-elf --image=multiboot2 -o %t.elf
// RUN: %mkfs_fat -F 16 -C %t.v16 16384
// RUN: %fat_tool disk %t.d16 --part %t.v16@2048:active
// RUN: %fat_tool kernel %t.elf %t.d16 --rtc base=2027-03-04T05:06:07 --until "file date done" --timeout 120 | %FileCheck %s
// RUN: %fat_tool kernel %t.elf %t.d16 --rtc base=2001-02-03T04:05:06 --until "file date done" --timeout 120 | %FileCheck %s --check-prefix=OLD
