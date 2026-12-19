// sys's block layer in 32-bit protected mode on a BIOS-booted machine: int
// 13h through os::legacy's real-mode thunk, so a disk the BIOS drives and
// the legacy ATA ports do not (here on an AHCI controller, the IDE bus
// empty) carries the FAT volume. inputs/int13_disk.k finds the volume and
// writes and reads back its last sector (int13_run.k's checks, 16-bit
// there); inputs/fs_ops.k runs every file operation (ata_run.k's checks),
// from an image whose code is far past the 64 KiB a 16-bit image reaches,
// first with one CPU, then with two, so the thread scheduler's timer runs
// across the calls. The host then checks the volume.

// SIZE: .text {{0*[1-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]*}} {{[0-9a-f]+}} TEXT

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-system-x86, llvm-objdump
// RUN: rm -rf %t.sys %t.disk %t.fs
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/int13_disk.k --target=i686-unknown-none-elf --image=multiboot2 -o %t.disk
// RUN: %kairo --sys-dir %t.sys %S/inputs/fs_ops.k --target=i686-unknown-none-elf --image=multiboot2 -o %t.fs
// RUN: %objdump -h %t.fs | FileCheck --check-prefix=SIZE %s
//
// one sector, through the extended calls
// RUN: rm -f %t.hv %t.hd
// RUN: %mkfs_fat -F 16 -C %t.hv 4096
// RUN: %fat_tool disk %t.hd --part %t.hv@2048:active
// RUN: %fat_tool kernel %t.disk %t.hd --ahci --until "legacy16 done" | FileCheck --check-prefix=HD %S/int13_run.k
// RUN: %fat_tool peek %t.hd 10239 | FileCheck --check-prefix=PAT %S/int13_run.k
//
// the file operations on FAT16, one CPU then two
// RUN: rm -f %t.v16 %t.d16
// RUN: %mkfs_fat -F 16 -C %t.v16 16384
// RUN: %fat_tool disk %t.d16 --part %t.v16@2048:active
// RUN: %fat_tool kernel %t.fs %t.d16 --ahci --smp 1 --until "legacy fs done" --timeout 120 | FileCheck %S/ata_run.k
// RUN: %fat_tool extract %t.d16 2048 32768 %t.a16
// RUN: %fsck_fat -n %t.a16
// RUN: %mtype -i %t.a16 ::/sub2/deep.txt | FileCheck --check-prefix=DEEP %S/ata_run.k
// RUN: rm -f %t.v16 %t.d16
// RUN: %mkfs_fat -F 16 -C %t.v16 16384
// RUN: %fat_tool disk %t.d16 --part %t.v16@2048:active
// RUN: %fat_tool kernel %t.fs %t.d16 --ahci --smp 2 --until "legacy fs done" --timeout 120 | FileCheck %S/ata_run.k
// RUN: %fat_tool extract %t.d16 2048 32768 %t.a16
// RUN: %fsck_fat -n %t.a16
