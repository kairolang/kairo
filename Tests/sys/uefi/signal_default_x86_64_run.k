// sys::signal's default action with no OS, run on UEFI x86_64 (the program is
// ../legacy/inputs/signal_default.k): a raise that nothing watches or ignores ends the
// program through the signal crash path, with the runtime's report or the program's own
// @handler(signal), which gets the Linux signal number; a raise of Child does nothing; a
// Watch that is gone leaves the signal at its default.

// REPORT:      before the raise
// REPORT-NEXT: kairo: interrupt (SIGINT)
// REPORT-NOT:  not reached
// TERM:        kairo: terminated (SIGTERM)
// HANDLER:     signal handler: kairo: interrupt (SIGINT) signal 2
// HANDLER-NOT: not reached
// HTERM:       signal handler: kairo: terminated (SIGTERM) signal 15
// DROPPED:     watched raise: the program went on
// DROPPED:     kairo: interrupt (SIGINT)
// CHILD:       child raise: the program went on
// CHILD:       kairo: interrupt (SIGINT)

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-uefi
// RUN: rm -rf %t.sys %t.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/signal_default.k --target=x86_64-unknown-uefi -o %t.efi
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/signal_default.k -DTERM --target=x86_64-unknown-uefi -o %t.term.efi
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/signal_default.k %S/../legacy/inputs/signal_hooks.k --target=x86_64-unknown-uefi -o %t.h.efi
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/signal_default.k %S/../legacy/inputs/signal_hooks.k -DTERM --target=x86_64-unknown-uefi -o %t.ht.efi
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/signal_default.k -DDROPPED --target=x86_64-unknown-uefi -o %t.d.efi
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/signal_default.k -DCHILD --target=x86_64-unknown-uefi -o %t.c.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --until "(SIGINT)" | %FileCheck %s --check-prefix=REPORT %}
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.term.efi --until "(SIGTERM)" | %FileCheck %s --check-prefix=TERM %}
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.h.efi --until "signal 2" | %FileCheck %s --check-prefix=HANDLER %}
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.ht.efi --until "signal 15" | %FileCheck %s --check-prefix=HTERM %}
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.d.efi --until "(SIGINT)" | %FileCheck %s --check-prefix=DROPPED %}
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.c.efi --until "(SIGINT)" | %FileCheck %s --check-prefix=CHILD %}
