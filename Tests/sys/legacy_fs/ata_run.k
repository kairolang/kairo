// sys::fs on a legacy BIOS machine in protected mode: the FAT driver over
// ATA PIO, on QEMU's IDE disk. inputs/fs_ops.k runs every operation (create,
// write, read back, long names, directories, rename, truncate, a file over
// many clusters, a directory past one cluster, remove, the errors, the
// listing) on a fresh volume, three times:
//   - FAT12 of a floppy's size, the active one of two MBR partitions (the
//     other, FAT16, must stay untouched: the root is the boot partition);
//   - FAT16 on MBR;
//   - FAT32 on GPT whose primary header is broken, so the backup is read.
// The host then checks each volume (fsck.fat -n, mdir, mtype, or their
// stand-ins in inputs/fat_tool.py): the driver's writes must be valid FAT.

// CHECK:      legacy fs:
// CHECK-NEXT: write and read ok
// CHECK-NEXT: metadata ok
// CHECK-NEXT: long names ok
// CHECK-NEXT: current dir ok
// CHECK-NEXT: rename ok
// CHECK-NEXT: case rename ok
// CHECK-NEXT: truncate ok
// CHECK-NEXT: truncate on open ok
// CHECK-NEXT: big file ok
// CHECK-NEXT: big directory ok
// CHECK-NEXT: remove ok
// CHECK-NEXT: errors ok
// CHECK-NEXT: hello.txt
// CHECK-NEXT: long file name.txt
// CHECK-NEXT: long file name two.txt
// CHECK-NEXT: EXACTLY13.ABC
// CHECK-NEXT: sub2/
// CHECK-NEXT: trunc.bin
// CHECK-NEXT: big.bin
// CHECK-NEXT: dir/
// CHECK-NEXT: victim.txt
// CHECK-NEXT: many/
// CHECK-NEXT: legacy fs done

// LS-DAG: /hello.txt
// LS-DAG: /long file name.txt
// LS-DAG: /long file name two.txt
// LS-DAG: /EXACTLY13.ABC
// LS-DAG: /sub2/deep.txt
// LS-DAG: /dir/moved.txt
// LS-DAG: /victim.txt
// LS-DAG: /many/a file with long name 00.t
// LS-DAG: /many/a file with long name 39.t
// LS-NOT: lower.txt
// LS-NOT: gone.txt

// HELLO: hello again
// MOVED: lower
// DEEP: deep
// LONG: second
// EMPTY-NOT: hello

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-system-x86
// RUN: rm -rf %t.sys %t.elf
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/fs_ops.k --target=i686-unknown-none-elf --image=multiboot2 -o %t.elf
//
// FAT12, the boot partition of two
// RUN: rm -f %t.v12 %t.decoy %t.d12
// RUN: %mkfs_fat -F 12 -C %t.v12 1440
// RUN: %mkfs_fat -F 16 -C %t.decoy 4096
// RUN: %fat_tool disk %t.d12 --part %t.decoy@2048 --part %t.v12@20480:active
// RUN: %fat_tool kernel %t.elf %t.d12 --until "legacy fs done" --timeout 120 | FileCheck %s
// RUN: %fat_tool extract %t.d12 20480 2880 %t.a12
// RUN: %fsck_fat -n %t.a12
// RUN: %mdir -/ -b -i %t.a12 ::/ | FileCheck --check-prefix=LS %s
// RUN: %mtype -i %t.a12 ::/hello.txt | FileCheck --check-prefix=HELLO %s
// RUN: %mtype -i %t.a12 ::/dir/moved.txt | FileCheck --check-prefix=MOVED %s
// RUN: %fat_tool extract %t.d12 2048 8192 %t.adecoy
// RUN: %fsck_fat -n %t.adecoy
// RUN: %mdir -/ -b -i %t.adecoy ::/ | FileCheck --allow-empty --check-prefix=EMPTY %s
//
// FAT16 on MBR
// RUN: rm -f %t.v16 %t.d16
// RUN: %mkfs_fat -F 16 -C %t.v16 16384
// RUN: %fat_tool disk %t.d16 --part %t.v16@2048:active
// RUN: %fat_tool kernel %t.elf %t.d16 --until "legacy fs done" --timeout 120 | FileCheck %s
// RUN: %fat_tool extract %t.d16 2048 32768 %t.a16
// RUN: %fsck_fat -n %t.a16
// RUN: %mdir -/ -b -i %t.a16 ::/ | FileCheck --check-prefix=LS %s
// RUN: %mtype -i %t.a16 ::/sub2/deep.txt | FileCheck --check-prefix=DEEP %s
//
// FAT32 on GPT, the primary header broken
// RUN: rm -f %t.v32 %t.d32
// RUN: %mkfs_fat -F 32 -C %t.v32 65536
// RUN: %fat_tool disk %t.d32 --gpt --bad-primary --part %t.v32@2048:active
// RUN: %fat_tool kernel %t.elf %t.d32 --until "legacy fs done" --timeout 120 | FileCheck %s
// RUN: %fat_tool extract %t.d32 2048 131072 %t.a32
// RUN: %fsck_fat -n %t.a32
// RUN: %mdir -/ -b -i %t.a32 ::/ | FileCheck --check-prefix=LS %s
// RUN: %mtype -i "%t.a32" "::/long file name two.txt" | FileCheck --check-prefix=LONG %s
