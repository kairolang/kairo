// The FAT driver under threads: three threads each create, write, rename and
// remove files in one directory at once (inputs/fs_threads.k) on FAT12, FAT16
// and FAT32 volumes, on one core and on two. The program reads every survivor
// back; the host then checks that each volume is valid FAT (no lost or
// cross-linked cluster, the copies of the FAT equal) and holds exactly the
// files the threads kept.

// CHECK:      fs threads:
// CHECK-NEXT: fs threads: 0 calls failed, 33 files read back, 0 wrong
// CHECK-NEXT: fs threads done

// LS-COUNT-33: {{^::/par/}}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-system-x86
// RUN: rm -rf %t.sys %t.elf
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/fs_threads.k --target=i686-unknown-none-elf --image=multiboot2 -o %t.elf
//
// FAT12 on one core
// RUN: rm -f %t.v12 %t.d12
// RUN: %mkfs_fat -F 12 -C %t.v12 1440
// RUN: %fat_tool disk %t.d12 --part %t.v12@2048:active
// RUN: %fat_tool kernel %t.elf %t.d12 --until "fs threads done" --timeout 120 --smp 1 | FileCheck %s
// RUN: %fat_tool extract %t.d12 2048 2880 %t.a12
// RUN: %fsck_fat -n %t.a12
// RUN: %mdir -/ -b -i %t.a12 ::/ | FileCheck --check-prefix=LS %s
//
// FAT16 on one core and on two
// RUN: rm -f %t.v16 %t.d16
// RUN: %mkfs_fat -F 16 -C %t.v16 16384
// RUN: %fat_tool disk %t.d16 --part %t.v16@2048:active
// RUN: %fat_tool kernel %t.elf %t.d16 --until "fs threads done" --timeout 120 --smp 1 | FileCheck %s
// RUN: %fat_tool extract %t.d16 2048 32768 %t.a16
// RUN: %fsck_fat -n %t.a16
// RUN: %mdir -/ -b -i %t.a16 ::/ | FileCheck --check-prefix=LS %s
// RUN: rm -f %t.v16 %t.d16
// RUN: %mkfs_fat -F 16 -C %t.v16 16384
// RUN: %fat_tool disk %t.d16 --part %t.v16@2048:active
// RUN: %fat_tool kernel %t.elf %t.d16 --until "fs threads done" --timeout 120 --smp 2 | FileCheck %s
// RUN: %fat_tool extract %t.d16 2048 32768 %t.a16
// RUN: %fsck_fat -n %t.a16
// RUN: %mdir -/ -b -i %t.a16 ::/ | FileCheck --check-prefix=LS %s
//
// FAT32 on one core
// RUN: rm -f %t.v32 %t.d32
// RUN: %mkfs_fat -F 32 -C %t.v32 65536
// RUN: %fat_tool disk %t.d32 --part %t.v32@2048:active
// RUN: %fat_tool kernel %t.elf %t.d32 --until "fs threads done" --timeout 120 --smp 1 | FileCheck %s
// RUN: %fat_tool extract %t.d32 2048 131072 %t.a32
// RUN: %fsck_fat -n %t.a32
// RUN: %mdir -/ -b -i %t.a32 ::/ | FileCheck --check-prefix=LS %s
