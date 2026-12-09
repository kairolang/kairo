// sys::watch as a Windows program under Wine: lib_watch_portable_run.k,
// through ReadDirectoryChangesW since Wine has no ReadDirectoryChangesExW
// (the program prints which one it uses), on the completion port.

// REQUIRES: shell, wine, sysroot-x86_64-windows-gnu
// RUN: rm -rf %t && mkdir -p %t/run
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys -DKAIRO_SYS_TEST --target=x86_64-windows-gnu %S/lib_watch_portable_run.k -o %t/watch.exe --cache-dir %t/c
// RUN: cd %t/run && env WATCH_UNDER_WINE=1 %wine %t/watch.exe | %FileCheck %s
// CHECK: extended records: false
// CHECK-NOT: FAIL
// CHECK: done
