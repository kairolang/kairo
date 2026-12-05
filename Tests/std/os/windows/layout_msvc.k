// The std::os::windows shim (kos/windows.hh: the SDK include order, the
// generated constants, the layout asserts) compiles on every msvc target.
// This file is only comments, so it is its own empty C++ translation unit.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, sysroot-x86_64-windows-msvc, sysroot-i686-windows-msvc, sysroot-aarch64-windows-msvc
// RUN: %kcc --target=x86_64-windows-msvc -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include -include kos/windows.hh -x c++ %s
// RUN: %kcc --target=i686-windows-msvc -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include -include kos/windows.hh -x c++ %s
// RUN: %kcc --target=aarch64-windows-msvc -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include -include kos/windows.hh -x c++ %s
