// sys::start has work only on the hosted OSes: on UEFI, as on WASI and the
// no-OS targets, the module is empty, so the image gets no object, no
// symbol and no constructor from it. On Linux the same module registers a
// constructor at init priority 102.

// UEFI-NOT: sys::start::
// LINUX: .init_array.102
// LINUXSYM: B kairo::sys::start::started

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-uefi, llvm-nm, llvm-objdump
// RUN: rm -rf %t.sys %t.efi %t.efi.kobj %t.exe %t.exe.kobj
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/fs_run.k --target=x86_64-unknown-uefi --save-temps -o %t.efi
// RUN: test ! -e %t.efi.kobj/kairo/sys/start.o
// RUN: %nm -C %t.efi.kobj/kairo/sys/*.o | %FileCheck --check-prefix=UEFI %s
// RUN: %kairo --sys-dir %t.sys %S/../lib_start_std_fds_run.k --target=x86_64-linux-musl --save-temps -o %t.exe
// RUN: %objdump -h %t.exe.kobj/kairo/sys/start.o | %FileCheck --check-prefix=LINUX %s
// RUN: %nm -C %t.exe.kobj/kairo/sys/start.o | %FileCheck --check-prefix=LINUXSYM %s
