// The ATA PIO block layer under threads (inputs/ata_threads.k): three threads
// write and read back sectors of one disk at the same time, on one core and
// on two. Each command is a sequence of port accesses of one controller, so
// the driver's device lock must keep every transfer whole.

// CHECK:      ata threads:
// CHECK-NEXT: ata threads: every transfer intact
// CHECK-NEXT: ata threads done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-system-x86
// RUN: rm -rf %t.sys %t.elf %t.v16 %t.d16
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/ata_threads.k --target=i686-unknown-none-elf --image=multiboot2 -o %t.elf
// RUN: %mkfs_fat -F 16 -C %t.v16 16384
// RUN: %fat_tool disk %t.d16 --part %t.v16@2048:active
// RUN: %fat_tool kernel %t.elf %t.d16 --until "ata threads done" --timeout 120 --smp 1 | FileCheck %s
// RUN: %fat_tool kernel %t.elf %t.d16 --until "ata threads done" --timeout 120 --smp 2 | FileCheck %s
// RUN: %fat_tool extract %t.d16 2048 32768 %t.a16
// RUN: %fsck_fat -n %t.a16
