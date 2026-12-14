// sys::osthread on an i686 UEFI image: a `thread` global per thread, and the
// main thread's from the start code before the static constructors run
// (a descriptor FS selects, holding a stand-in TEB). The image builds where
// the sysroot is; it runs where QEMU has i686 UEFI firmware.
// (../legacy/inputs/threads_program.k, ../legacy/inputs/tls_program.k)

// CHECK: threads tls: 1701 1702 1703, main 1
// MAIN: tls main: counter 42, zeroed 84, label per-thread ok

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-i686-uefi, shell
// RUN: rm -rf %t.sys %t.efi %t.main.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_program.k -DTLS --target=i686-unknown-uefi -o %t.efi
// RUN: %if uefi-run-i686 %{ %uefi_run i686 %t.efi --until "done" | %FileCheck %s %}
// RUN: %kairo %S/../legacy/inputs/tls_program.k --target=i686-unknown-uefi -o %t.main.efi
// RUN: %if uefi-run-i686 %{ %uefi_run i686 %t.main.efi --until "thread ok" | %FileCheck %s --check-prefix=MAIN %}
