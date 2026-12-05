// The std::os::windows shim (kos/windows.hh: the SDK include order, the
// generated constants, the layout asserts) compiles on every mingw target.
// This file is only comments, so it is its own empty C++ translation unit.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, sysroot-x86_64-windows-gnu, sysroot-i686-windows-gnu, sysroot-aarch64-windows-gnu, sysroot-armv7-windows-gnu
// RUN: %kcc --target=x86_64-windows-gnu -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include -include kos/windows.hh -x c++ %s
// RUN: %kcc --target=i686-windows-gnu -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include -include kos/windows.hh -x c++ %s
// RUN: %kcc --target=aarch64-windows-gnu -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include -include kos/windows.hh -x c++ %s
// RUN: %kcc --target=armv7-windows-gnu -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include -include kos/windows.hh -x c++ %s
