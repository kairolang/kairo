// sys's block layer where no BIOS can be called: 64-bit code drives the
// ATA controller in PIO mode on the legacy channels. A 32-bit Multiboot
// stage (os/legacy/inputs/long_stage.c) enters long mode and starts the
// 64-bit image from the initrd; inputs/fs_ops.k then runs every file
// operation on QEMU's IDE disk (ata_run.k's checks, there from 32-bit code,
// which a BIOS-booted machine serves through int 13h). The host checks the
// volume.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-system-x86
// RUN: rm -rf %t.sys %t.stage %t.x64
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo %S/../../os/legacy/inputs/long_stage.c --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --image=multiboot2 --entry stage_main -o %t.stage
// RUN: %kairo --sys-dir %t.sys %S/inputs/fs_ops.k --target=x86_64-unknown-none-elf --image=flat --image-base 0x400000 -o %t.x64
// RUN: rm -f %t.v16 %t.d16
// RUN: %mkfs_fat -F 16 -C %t.v16 16384
// RUN: %fat_tool disk %t.d16 --part %t.v16@2048:active
// RUN: %fat_tool kernel %t.stage %t.d16 --initrd %t.x64 --x86_64 --until "legacy fs done" --timeout 120 | FileCheck %S/ata_run.k
// RUN: %fat_tool extract %t.d16 2048 32768 %t.a16
// RUN: %fsck_fat -n %t.a16
// RUN: %mtype -i %t.a16 ::/sub2/deep.txt | FileCheck --check-prefix=DEEP %S/ata_run.k
