// Tests/std/fs_portable_run.k on a legacy BIOS, on a FAT16 volume.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-system-x86
// RUN: rm -rf %t.elf %t.v16 %t.d16
// RUN: %kairo %S/../../std/fs_portable_run.k --target=i686-unknown-none-elf --image=multiboot2 -A SC392 -o %t.elf
// RUN: %mkfs_fat -F 16 -C %t.v16 16384
// RUN: %fat_tool disk %t.d16 --part %t.v16@2048:active
// RUN: %fat_tool kernel %t.elf %t.d16 --until "fs portable done" --timeout 120 | %FileCheck %S/../../std/fs_portable_run.k
