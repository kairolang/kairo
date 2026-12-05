// Every constant std::os::windows re-exports has the value clang gives the
// same macro, converted to the constant's C type, on each mingw target:
// the oracle captures every macro, then static_asserts Kairo's emitted
// value against it.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, sysroot-x86_64-windows-gnu, sysroot-i686-windows-gnu, sysroot-aarch64-windows-gnu, sysroot-armv7-windows-gnu
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 %S/../../../../Scripts/std_os_consts.py oracle %S/../../../../Lib/std/os/windows/consts.k -o %t/oracle.cpp
// RUN: %kairo %S/../../../../Lib/std/os/windows/consts.k --type-check-only --target x86_64-windows-gnu --emit-headers %t/x86_64-windows-gnu
// RUN: %kcc --target=x86_64-windows-gnu -std=c++20 -fsyntax-only -I %t/x86_64-windows-gnu -I %S/../../../../Lib/std/os/include %t/oracle.cpp
// RUN: %kairo %S/../../../../Lib/std/os/windows/consts.k --type-check-only --target i686-windows-gnu --emit-headers %t/i686-windows-gnu
// RUN: %kcc --target=i686-windows-gnu -std=c++20 -fsyntax-only -I %t/i686-windows-gnu -I %S/../../../../Lib/std/os/include %t/oracle.cpp
// RUN: %kairo %S/../../../../Lib/std/os/windows/consts.k --type-check-only --target aarch64-windows-gnu --emit-headers %t/aarch64-windows-gnu
// RUN: %kcc --target=aarch64-windows-gnu -std=c++20 -fsyntax-only -I %t/aarch64-windows-gnu -I %S/../../../../Lib/std/os/include %t/oracle.cpp
// RUN: %kairo %S/../../../../Lib/std/os/windows/consts.k --type-check-only --target armv7-windows-gnu --emit-headers %t/armv7-windows-gnu
// RUN: %kcc --target=armv7-windows-gnu -std=c++20 -fsyntax-only -I %t/armv7-windows-gnu -I %S/../../../../Lib/std/os/include %t/oracle.cpp
