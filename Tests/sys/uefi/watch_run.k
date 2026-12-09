// sys::watch's stand-in on UEFI (case 62 of the design): watch_lib/standin.k
// booted from a plain FAT disk (QEMU's FAT view with a throwaway overlay:
// the view itself cannot write a moved file back). Every change the program
// makes through sys::fs comes as its exact event, in order: a write through
// a handle opened before the watcher, a truncating open, moves inside one
// directory and across two, a renamed directory. A handle to a removed or
// replaced file names nothing; queued events come before Stopped when the
// root goes, and none after close; a full journal gives Rescan(""); two
// threads' files all come, each thread's in order. The firmware renames no
// directory holding an open file, and says so.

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
// CHECK-NEXT: rename /wt/sub2: PermissionDenied
// CHECK-NEXT: 1 C sub2/h.txt.
// CHECK-NEXT: 1 M sub2/h.txt
// CHECK-NEXT: rename onto an existing name:
// CHECK-NEXT: 1 C x.txt.
// CHECK-NEXT: 2 C x.txt.
// CHECK-NEXT: 1 C y.txt.
// CHECK-NEXT: 2 C y.txt.
// CHECK-NEXT: -
// CHECK-NEXT: 1 R x.txt>y.txt.
// CHECK-NEXT: 2 R x.txt>y.txt.
// CHECK-NEXT: 1 M y.txt
// CHECK-NEXT: 2 M y.txt
// CHECK-NEXT: a removed file's handle:
// CHECK-NEXT: 1 C z.txt.
// CHECK-NEXT: 2 C z.txt.
// CHECK-NEXT: 1 D z.txt.
// CHECK-NEXT: 2 D z.txt.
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
// REQUIRES: shell, sysroot-x86_64-uefi
// RUN: rm -rf %t.sys %t.efi %t.files && mkdir -p %t.files
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys -DKAIRO_SYS_TEST %S/../watch_lib/standin.k --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --files %t.files --scratch --until "watch stand-in done" | %FileCheck %s %}
