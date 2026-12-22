// inputs/create_dir_at.k on a legacy BIOS machine in protected mode, booted
// on a fresh FAT16 volume.

// CHECK:      under ok
// CHECK-NEXT: taken ok
// CHECK-NEXT: paths ok
// CHECK-NEXT: no directory ok
// CHECK-NEXT: open_at ok
// CHECK-NEXT: metadata_at ok
// CHECK-NEXT: remove_at ok
// CHECK-NEXT: rename_at ok
// CHECK-NEXT: empty name ok
// CHECK-NEXT: create dir at done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-system-x86
// RUN: rm -rf %t.sys %t.elf %t.v16 %t.d16
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/create_dir_at.k --target=i686-unknown-none-elf --image=multiboot2 -o %t.elf
// RUN: %mkfs_fat -F 16 -C %t.v16 16384
// RUN: %fat_tool disk %t.d16 --part %t.v16@2048:active
// RUN: %fat_tool kernel %t.elf %t.d16 --until "create dir at done" --timeout 120 | FileCheck %s
