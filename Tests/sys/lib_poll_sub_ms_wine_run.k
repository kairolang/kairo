// sys::poll as a Windows program under Wine: lib_poll_sub_ms_run.k's waits
// below a millisecond. The program loads with ntdll's wait completion
// packet calls missing (they are looked up, not imported), and says which
// timer it ran with: Wine has no packets, so there only the lower bounds
// are checked, and the exact bound runs on Windows 8 and later.

// REQUIRES: shell, wine, sysroot-x86_64-windows-gnu
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys --target=x86_64-windows-gnu %S/lib_poll_sub_ms_run.k -o %t/sub_ms.exe --cache-dir %t/c
// RUN: %wine %t/sub_ms.exe | %FileCheck %s
// CHECK: timer: {{exact|whole milliseconds}}
// CHECK-NEXT: ok
