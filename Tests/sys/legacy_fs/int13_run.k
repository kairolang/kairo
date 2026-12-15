// sys's block layer in 16-bit code, through int 13h: a two-stage image finds
// the root volume, reads its boot sector, and writes the volume's last
// sector (free on a fresh volume) and reads it back (inputs/int13_disk.k).
// On a hard disk the BIOS has the extended calls (AH=42h/43h); SeaBIOS's
// floppy drive has none, so a FAT12 floppy with no partition table is read
// and written by cylinder, head and sector after AH=08h's geometry. The
// host checks the sector and the volume. (A 16-bit image reaches the first
// 64 KiB only, which holds this test but not the whole FAT driver: the file
// operations run in protected mode, ata_run.k.)

// HD:      legacy16 disk:
// HD-NEXT: hard disk
// HD-NEXT: extended calls
// HD-NEXT: boot sector ok
// HD-NEXT: write and read back ok
// HD-NEXT: legacy16 done

// FD:      legacy16 disk:
// FD-NEXT: floppy
// FD-NEXT: chs calls
// FD-NEXT: boot sector ok
// FD-NEXT: write and read back ok
// FD-NEXT: legacy16 done

// PAT: 03 0a 11 18 1f 26 2d 34

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-system-x86
// RUN: rm -rf %t.sys %t.s1 %t.s2
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo %S/../legacy/inputs/stage1.k --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=boot-sector -o %t.s1
// RUN: %kairo --sys-dir %t.sys %S/inputs/int13_disk.k --target=i686-unknown-none-code16 -Oz --image=flat -o %t.s2
//
// a hard disk with an MBR partition
// RUN: rm -f %t.hv %t.hd
// RUN: %mkfs_fat -F 16 -C %t.hv 4096
// RUN: %fat_tool disk %t.hd --boot %t.s1 --stage %t.s2@1 --part %t.hv@2048:active
// RUN: %fat_tool bios %t.hd --until "legacy16 done" | FileCheck --check-prefix=HD %s
// RUN: %fat_tool peek %t.hd 10239 | FileCheck --check-prefix=PAT %s
// RUN: %fat_tool extract %t.hd 2048 8192 %t.hv2
// RUN: %fsck_fat -n %t.hv2
//
// a floppy with no table, the hard disk holding no FAT volume
// RUN: rm -f %t.fd %t.hd0
// RUN: %mkfs_fat -F 12 -C %t.fd 1440
// RUN: %fat_tool disk %t.hd0 --boot %t.s1 --stage %t.s2@1
// RUN: %fat_tool bios %t.hd0 --fda %t.fd --until "legacy16 done" | FileCheck --check-prefix=FD %s
// RUN: %fat_tool peek %t.fd 2879 | FileCheck --check-prefix=PAT %s
// RUN: %fsck_fat -n %t.fd
