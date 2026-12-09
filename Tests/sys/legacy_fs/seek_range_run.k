// sys::fs::seek at the edges of the FAT driver's arithmetic
// (inputs/seek_range.k): a sum that overflows i64, passes 4 GiB or goes below
// zero is InvalidInput, and the position stays.

// CHECK:      seek range:
// CHECK-NEXT: refused ok
// CHECK-NEXT: position kept ok
// CHECK-NEXT: seek ok
// CHECK-NEXT: seek range done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-system-x86
// RUN: rm -rf %t.sys %t.elf %t.v16 %t.d16 %t.a16
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/seek_range.k --target=i686-unknown-none-elf --image=multiboot2 -o %t.elf
// RUN: %mkfs_fat -F 16 -C %t.v16 16384
// RUN: %fat_tool disk %t.d16 --part %t.v16@2048:active
// RUN: %fat_tool kernel %t.elf %t.d16 --until "seek range done" --timeout 120 | FileCheck %s
// RUN: %fat_tool extract %t.d16 2048 32768 %t.a16
// RUN: %fsck_fat -n %t.a16
