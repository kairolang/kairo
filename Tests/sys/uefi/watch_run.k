// sys::watch's stand-in on UEFI (case 62 of the design): watch_lib/standin.k
// booted on a fresh volume. Every change the program makes through sys::fs
// comes as its exact event, in order; a write through a handle opened
// before the watcher is a Modified; closing the last watcher clears
// sys::fs's hook. QEMU's virtual FAT volume cannot write back a moved file
// or directory, so the moves across directories run on legacy_fs only.

// CHECK:      watch stand-in:
// CHECK-NEXT: hook set: true
// CHECK-NEXT: watches 1 2 3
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
// CHECK-NEXT: 1 D sub/moved.txt.
// CHECK-NEXT: quiet
// CHECK-NEXT: close: 1 false
// CHECK-NEXT: hook set: false
// CHECK-NEXT: watch stand-in done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-uefi
// RUN: rm -rf %t.sys %t.efi %t.files && mkdir -p %t.files
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys -DKAIRO_SYS_TEST %S/../watch_lib/standin.k --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --files %t.files | %FileCheck %s %}
