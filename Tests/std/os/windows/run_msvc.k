// inputs/calls.k runs under Wine for the x86 Windows SDK targets: every group
// of std::os::windows returns what the checks expect, including the error
// paths (GetLastError after CloseHandle of a null handle, a socket call
// before WSAStartup, a missing file).

// --- lit wiring -----------------------------------------------------------
// REQUIRES: wine, sysroot-x86_64-windows-msvc, sysroot-i686-windows-msvc
// RUN: rm -rf %t && mkdir -p %t
// RUN: %kairo %S/inputs/calls.k --target=x86_64-windows-msvc -o %t/x86_64.exe --cache-dir %t/c1
// RUN: %wine %t/x86_64.exe | %FileCheck %s
// RUN: %kairo %S/inputs/calls.k --target=i686-windows-msvc -o %t/i686.exe --cache-dir %t/c2
// RUN: %wine %t/i686.exe | %FileCheck %s
// CHECK: all groups ok
