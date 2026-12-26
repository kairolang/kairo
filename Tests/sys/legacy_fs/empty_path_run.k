// An empty path is NotFound for every sys::fs call on a legacy BIOS: the
// program of Tests/sys/lib_fs_empty_path_run.k, on a FAT16 volume.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-system-x86
// RUN: rm -rf %t.sys %t.elf %t.v16 %t.d16
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../lib_fs_empty_path_run.k --target=i686-unknown-none-elf --image=multiboot2 -A SC392 -o %t.elf
// RUN: %mkfs_fat -F 16 -C %t.v16 16384
// RUN: %fat_tool disk %t.d16 --part %t.v16@2048:active
// RUN: %fat_tool kernel %t.elf %t.d16 --until "wrong" --timeout 120 | %FileCheck %S/../lib_fs_empty_path_run.k
