// sys's root volume is on the drive the machine booted, not the first disk
// that holds FAT. Both hard disks hold an active FAT volume. In 16-bit code
// a chain loader on the first disk enters the program from the second
// (0x81) with that drive in DL (inputs/stage1_next.k); the start code keeps
// it and the root is the second disk's volume. Under Multiboot QEMU names
// the first hard disk (0x80) and no partition: the root is that disk's
// boot volume, reached through the BIOS, which booted the machine.
// (inputs/boot_drive.k)

// BIOS:      boot drive: root on unit 81 at 1000
// BIOS-NEXT: boot drive done

// MB:      boot drive: root on unit 80 at 800
// MB-NEXT: boot drive done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-system-x86
// RUN: rm -rf %t.sys %t.s1 %t.s2 %t.elf %t.va %t.vb %t.da %t.db
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo %S/inputs/stage1_next.k --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=boot-sector -o %t.s1
// RUN: %kairo --sys-dir %t.sys %S/inputs/boot_drive.k --target=i686-unknown-none-code16 -Oz --image=flat -o %t.s2
// RUN: %mkfs_fat -F 16 -C %t.va 4096
// RUN: %mkfs_fat -F 16 -C %t.vb 4096
// RUN: %fat_tool disk %t.da --boot %t.s1 --part %t.va@2048:active
// RUN: %fat_tool disk %t.db --stage %t.s2@1 --part %t.vb@4096:active
// RUN: %fat_tool bios %t.da --hdb %t.db --until "boot drive done" | FileCheck --check-prefix=BIOS %s
// RUN: %kairo --sys-dir %t.sys %S/inputs/boot_drive.k --target=i686-unknown-none-elf --image=multiboot2 -o %t.elf
// RUN: %fat_tool kernel %t.elf %t.da --hdb %t.db --until "boot drive done" | FileCheck --check-prefix=MB %s
