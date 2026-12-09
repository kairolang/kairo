// sys::poll as a Windows program under Wine: lib_poll_many_handles_run.k's
// 100 handles on one completion port, and read_nonblocking's event of each
// thread, used again on one thread and made on a second.

// REQUIRES: shell, wine, sysroot-x86_64-windows-gnu
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys --target=x86_64-windows-gnu %S/lib_poll_many_handles_run.k -o %t/many.exe --cache-dir %t/c
// RUN: %wine %t/many.exe | %FileCheck %s
// CHECK: ok
