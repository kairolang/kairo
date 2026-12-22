// inputs/open_options.k on a legacy BIOS machine in protected mode, booted
// on a fresh FAT16 volume.

// CHECK:      nofollow ok
// CHECK-NEXT: directory ok
// CHECK-NEXT: refused ok
// CHECK-NEXT: handle ok
// CHECK-NEXT: open options done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-system-x86
// RUN: rm -rf %t.sys %t.elf %t.v16 %t.d16
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/open_options.k --target=i686-unknown-none-elf --image=multiboot2 -o %t.elf
// RUN: %mkfs_fat -F 16 -C %t.v16 16384
// RUN: %fat_tool disk %t.d16 --part %t.v16@2048:active
// RUN: %fat_tool kernel %t.elf %t.d16 --until "open options done" --timeout 120 | FileCheck %s
