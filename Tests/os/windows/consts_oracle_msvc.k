// Every constant os::windows re-exports has the value clang gives the
// same macro, converted to the constant's C type, on each msvc target:
// the oracle captures every macro, then static_asserts Kairo's emitted
// value against it.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, sysroot-x86_64-windows-msvc, sysroot-i686-windows-msvc, sysroot-aarch64-windows-msvc
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 %S/../../../Scripts/os_gen.py oracle --family windows --target x86_64-windows-msvc --tmp %t --kairo %kairo_bin
// RUN: python3 %S/../../../Scripts/os_gen.py oracle --family windows --target i686-windows-msvc --tmp %t --kairo %kairo_bin
// RUN: python3 %S/../../../Scripts/os_gen.py oracle --family windows --target aarch64-windows-msvc --tmp %t --kairo %kairo_bin
