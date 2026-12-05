// Every constant std::os::windows re-exports has the value clang gives the
// same macro, converted to the constant's C type, on each msvc target:
// the oracle captures every macro, then static_asserts Kairo's emitted
// value against it.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, sysroot-x86_64-windows-msvc, sysroot-i686-windows-msvc, sysroot-aarch64-windows-msvc
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 %S/../../../../Scripts/std_os_consts.py oracle %S/../../../../Lib/std/os/windows/consts.k -o %t/oracle.cpp
// RUN: %kairo %S/../../../../Lib/std/os/windows/consts.k --type-check-only --target x86_64-windows-msvc --emit-headers %t/x86_64-windows-msvc
// RUN: %kcc --target=x86_64-windows-msvc -std=c++20 -fsyntax-only -I %t/x86_64-windows-msvc -I %S/../../../../Lib/std/os/include %t/oracle.cpp
// RUN: %kairo %S/../../../../Lib/std/os/windows/consts.k --type-check-only --target i686-windows-msvc --emit-headers %t/i686-windows-msvc
// RUN: %kcc --target=i686-windows-msvc -std=c++20 -fsyntax-only -I %t/i686-windows-msvc -I %S/../../../../Lib/std/os/include %t/oracle.cpp
// RUN: %kairo %S/../../../../Lib/std/os/windows/consts.k --type-check-only --target aarch64-windows-msvc --emit-headers %t/aarch64-windows-msvc
// RUN: %kcc --target=aarch64-windows-msvc -std=c++20 -fsyntax-only -I %t/aarch64-windows-msvc -I %S/../../../../Lib/std/os/include %t/oracle.cpp
