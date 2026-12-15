// sys::fs in 16-bit code over the FAT driver and int 13h, in an image past
// 64 KiB: its code has a segment of its own and its heap lies above 64 KiB,
// reached in unreal mode. int 13h takes a heap buffer by segment and offset;
// one that crosses a 64 KiB line goes through sys's buffer below 64 KiB
// (inputs/fs16_ops.k). The boot sector reads the image one sector a call
// (../../os/legacy/inputs/stage1_big.k). A FAT16 volume on a hard disk with
// the extended calls, then a FAT12 floppy by cylinder, head and sector,
// whose transfers are DMA. QEMU runs on KVM where the host has it: only KVM
// enforces real mode's 64 KiB segment limits.

// CHECK:      legacy16 fs:
// CHECK-NEXT: write and read ok
// CHECK-NEXT: big file ok
// CHECK-NEXT: rename ok
// CHECK-NEXT: remove ok
// CHECK-NEXT: hello.txt
// CHECK-NEXT: big.bin
// CHECK-NEXT: dir/
// CHECK-NEXT: moved.txt
// CHECK-NEXT: legacy16 fs done

// MOVED: long

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-system-x86
// RUN: rm -rf %t.sys %t.s1 %t.s2
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo %S/../../os/legacy/inputs/stage1_big.k --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=boot-sector -o %t.s1
// RUN: %kairo --sys-dir %t.sys %S/inputs/fs16_ops.k --target=i686-unknown-none-code16 -Oz --image=flat -o %t.s2
// RUN: test $(wc -c < %t.s2) -gt 65536
//
// a hard disk with an MBR partition
// RUN: rm -f %t.hv %t.hd
// RUN: %mkfs_fat -F 16 -C %t.hv 4096
// RUN: %fat_tool disk %t.hd --boot %t.s1 --stage %t.s2@1 --part %t.hv@2048:active
// RUN: env PATH=%S/../../os/legacy/inputs/kvm:$PATH %fat_tool bios %t.hd --until "legacy16 fs done" | FileCheck %s
// RUN: %fat_tool extract %t.hd 2048 8192 %t.hv2
// RUN: %fsck_fat -n %t.hv2
// RUN: %mtype -i %t.hv2 ::/moved.txt | FileCheck --check-prefix=MOVED %s
//
// a floppy with no table, the hard disk holding no FAT volume
// RUN: rm -f %t.fd %t.hd0
// RUN: %mkfs_fat -F 12 -C %t.fd 1440
// RUN: %fat_tool disk %t.hd0 --boot %t.s1 --stage %t.s2@1
// RUN: env PATH=%S/../../os/legacy/inputs/kvm:$PATH %fat_tool bios %t.hd0 --fda %t.fd --until "legacy16 fs done" | FileCheck %s
// RUN: %fsck_fat -n %t.fd
// RUN: %mtype -i %t.fd ::/moved.txt | FileCheck --check-prefix=MOVED %s
