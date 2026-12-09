// sys::watch's stand-in on a legacy BIOS machine in protected mode (case 62
// of the design): watch_lib/standin.k as a Multiboot kernel, on a fresh
// FAT16 volume on QEMU's IDE disk. Every change the program makes through
// sys::fs comes as its exact event, in order: a write through a handle
// opened before the watcher, renames inside one directory and across
// two (one event, or Created and Removed where one end is out of scope),
// a renamed directory as one event. Closing the last watcher clears
// sys::fs's hook.

// CHECK:      watch stand-in:
// CHECK-NEXT: hook set: true
// CHECK-NEXT: watches 1 2 3
// CHECK-NEXT: 1 C sub/
// CHECK-NEXT: 2 C sub/
// CHECK-NEXT: 1 C sub/new.txt.
// CHECK-NEXT: 1 M sub/new.txt
// CHECK-NEXT: 1 M early.txt
// CHECK-NEXT: 2 M early.txt
// CHECK-NEXT: 1 R sub/new.txt>sub/moved.txt.
// CHECK-NEXT: 1 C e.txt.
// CHECK-NEXT: 2 C e.txt.
// CHECK-NEXT: 3 C .
// CHECK-NEXT: 1 M e.txt
// CHECK-NEXT: 2 M e.txt
// CHECK-NEXT: 3 M
// CHECK-NEXT: 1 R sub/moved.txt>far.txt.
// CHECK-NEXT: 2 C far.txt.
// CHECK-NEXT: 1 R far.txt>sub/moved.txt.
// CHECK-NEXT: 2 D far.txt.
// CHECK-NEXT: 1 R sub>sub2/
// CHECK-NEXT: 2 R sub>sub2/
// CHECK-NEXT: 1 D sub2/moved.txt.
// CHECK-NEXT: quiet
// CHECK-NEXT: close: 1 false
// CHECK-NEXT: hook set: false
// CHECK-NEXT: watch stand-in done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-system-x86
// RUN: rm -rf %t.sys %t.elf %t.v16 %t.d16
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys -DKAIRO_SYS_TEST %S/../watch_lib/standin.k --target=i686-unknown-none-elf --image=multiboot2 -o %t.elf
// RUN: %mkfs_fat -F 16 -C %t.v16 16384
// RUN: %fat_tool disk %t.d16 --part %t.v16@2048:active
// RUN: %fat_tool kernel %t.elf %t.d16 --until "watch stand-in done" --timeout 120 | FileCheck %s
