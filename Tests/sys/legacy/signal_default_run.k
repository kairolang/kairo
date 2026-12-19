// sys::signal's default action with no OS, run on a legacy BIOS (i686; the program is
// inputs/signal_default.k): a raise that nothing watches or ignores ends the program through
// the signal crash path, with the runtime's report or the program's own @handler(signal), which
// gets the Linux signal number; a raise of Child does nothing; a Watch that is gone leaves the
// signal at its default.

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
// REQUIRES: shell, qemu-system-x86
// RUN: rm -rf %t.sys %t.elf %t.term %t.h %t.ht %t.d %t.c
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/signal_default.k --target=i686-unknown-none-elf --image=multiboot2 -o %t.elf
// RUN: %kairo --sys-dir %t.sys %S/inputs/signal_default.k -DTERM --target=i686-unknown-none-elf --image=multiboot2 -o %t.term
// RUN: %kairo --sys-dir %t.sys %S/inputs/signal_default.k %S/inputs/signal_hooks.k --target=i686-unknown-none-elf --image=multiboot2 -o %t.h
// RUN: %kairo --sys-dir %t.sys %S/inputs/signal_default.k %S/inputs/signal_hooks.k -DTERM --target=i686-unknown-none-elf --image=multiboot2 -o %t.ht
// RUN: %kairo --sys-dir %t.sys %S/inputs/signal_default.k -DDROPPED --target=i686-unknown-none-elf --image=multiboot2 -o %t.d
// RUN: %kairo --sys-dir %t.sys %S/inputs/signal_default.k -DCHILD --target=i686-unknown-none-elf --image=multiboot2 -o %t.c
// RUN: python3 %S/../../os/legacy/inputs/qemu_kernel.py %t.elf --until "(SIGINT)" | %FileCheck %s --check-prefix=REPORT
// RUN: python3 %S/../../os/legacy/inputs/qemu_kernel.py %t.term --until "(SIGTERM)" | %FileCheck %s --check-prefix=TERM
// RUN: python3 %S/../../os/legacy/inputs/qemu_kernel.py %t.h --until "signal 2" | %FileCheck %s --check-prefix=HANDLER
// RUN: python3 %S/../../os/legacy/inputs/qemu_kernel.py %t.ht --until "signal 15" | %FileCheck %s --check-prefix=HTERM
// RUN: python3 %S/../../os/legacy/inputs/qemu_kernel.py %t.d --until "(SIGINT)" | %FileCheck %s --check-prefix=DROPPED
// RUN: python3 %S/../../os/legacy/inputs/qemu_kernel.py %t.c --until "(SIGINT)" | %FileCheck %s --check-prefix=CHILD
