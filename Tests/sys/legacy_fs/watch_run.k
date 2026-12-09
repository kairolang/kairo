// sys::watch's stand-in on a legacy BIOS machine in protected mode (case 62
// of the design): watch_lib/standin.k as a Multiboot kernel, on a fresh
// FAT16 volume on QEMU's IDE disk. The same steps as uefi/watch_run.k; the
// FAT driver replaces and removes no open file, and says so, and a handle
// under a renamed directory names its file at the new path. An Entry path
// written with "\" names the right entry.

// CHECK:      watch stand-in:
// CHECK-NEXT: journaling: true
// CHECK-NEXT: watches 1 2 3 4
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
// CHECK-NEXT: 1 C bs.txt.
// CHECK-NEXT: 2 C bs.txt.
// CHECK-NEXT: 4 C .
// CHECK-NEXT: 1 M bs.txt
// CHECK-NEXT: 2 M bs.txt
// CHECK-NEXT: 4 M
// CHECK-NEXT: 1 R sub/moved.txt>far.txt.
// CHECK-NEXT: 2 C far.txt.
// CHECK-NEXT: 1 R far.txt>sub/moved.txt.
// CHECK-NEXT: 2 D far.txt.
// CHECK-NEXT: 1 R sub>sub2/
// CHECK-NEXT: 2 R sub>sub2/
// CHECK-NEXT: 1 D sub2/moved.txt.
// CHECK-NEXT: truncate on open:
// CHECK-NEXT: 1 M e.txt
// CHECK-NEXT: 2 M e.txt
// CHECK-NEXT: 3 M
// CHECK-NEXT: a handle under a renamed directory:
// CHECK-NEXT: 1 C sub2/h.txt.
// CHECK-NEXT: 1 R sub2>sub3/
// CHECK-NEXT: 2 R sub2>sub3/
// CHECK-NEXT: 1 M sub3/h.txt
// CHECK-NEXT: rename onto an existing name:
// CHECK-NEXT: 1 C x.txt.
// CHECK-NEXT: 2 C x.txt.
// CHECK-NEXT: 1 C y.txt.
// CHECK-NEXT: 2 C y.txt.
// CHECK-NEXT: -
// CHECK-NEXT: rename /wt/x.txt: IoError 11
// CHECK-NEXT: 1 M y.txt
// CHECK-NEXT: 2 M y.txt
// CHECK-NEXT: 1 M x.txt
// CHECK-NEXT: 2 M x.txt
// CHECK-NEXT: a removed file's handle:
// CHECK-NEXT: remove /wt/z.txt: IoError 11
// CHECK-NEXT: 1 C z.txt.
// CHECK-NEXT: 2 C z.txt.
// CHECK-NEXT: 1 M z.txt
// CHECK-NEXT: 2 M z.txt
// CHECK-NEXT: quiet
// CHECK-NEXT: close: 1 false
// CHECK-NEXT: journaling: false
// CHECK-NEXT: root removed:
// CHECK-NEXT: 1 D f.
// CHECK-NEXT: 1 X
// CHECK-NEXT: root renamed:
// CHECK-NEXT: 1 C g.
// CHECK-NEXT: 1 M g
// CHECK-NEXT: 1 X
// CHECK-NEXT: close with queued events:
// CHECK-NEXT: close: 1 false
// CHECK-NEXT: full journal:
// CHECK-NEXT: full: some true, rescan 1, last 1 S
// CHECK-NEXT: threads:
// CHECK-NEXT: threads: every made file came true, in order true, lost false
// CHECK-NEXT: threads: tracked handles left 0
// CHECK-NEXT: watch stand-in done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-system-x86
// RUN: rm -rf %t.sys %t.elf %t.v16 %t.d16
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys -DKAIRO_SYS_TEST %S/../watch_lib/standin.k --target=i686-unknown-none-elf --image=multiboot2 -o %t.elf
// RUN: %mkfs_fat -F 16 -C %t.v16 16384
// RUN: %fat_tool disk %t.d16 --part %t.v16@2048:active
// RUN: %fat_tool kernel %t.elf %t.d16 --until "watch stand-in done" --timeout 120 | FileCheck %s
