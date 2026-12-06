// Every constant os::windows re-exports has the value clang gives the
// same macro, converted to the constant's C type, on each mingw target:
// the oracle captures every macro, then static_asserts Kairo's emitted
// value against it.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, sysroot-x86_64-windows-gnu, sysroot-i686-windows-gnu, sysroot-aarch64-windows-gnu, sysroot-armv7-windows-gnu
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 %S/../../../Scripts/os_gen.py oracle --family windows --target x86_64-windows-gnu --tmp %t --kairo %kairo_bin
// RUN: python3 %S/../../../Scripts/os_gen.py oracle --family windows --target i686-windows-gnu --tmp %t --kairo %kairo_bin
// RUN: python3 %S/../../../Scripts/os_gen.py oracle --family windows --target aarch64-windows-gnu --tmp %t --kairo %kairo_bin
// RUN: python3 %S/../../../Scripts/os_gen.py oracle --family windows --target armv7-windows-gnu --tmp %t --kairo %kairo_bin
