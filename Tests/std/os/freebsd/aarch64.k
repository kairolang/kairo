// std::os on FreeBSD aarch64: the shim compiles alone (its static_asserts
// included), every constant of std::os::posix and std::os::freebsd has the
// value clang gives the same macro, and one call from each group of both
// modules links. No runner for this system exists here: smoke.k beside
// this file and posix/smoke.k run and exit 0 on the system itself.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, sysroot-aarch64-freebsd
// RUN: rm -rf %t && mkdir -p %t
// RUN: echo '#include "kos/freebsd.hh"' | %kcc --target=aarch64-unknown-freebsd -x c++ -std=c++20 -fsyntax-only -I %S/../../../../Lib/std/os/include -
// RUN: python3 %S/../../../../Scripts/std_os_consts.py oracle %S/../../../../Lib/std/os/posix/consts.k -o %t/posix.cpp
// RUN: %kairo %S/../../../../Lib/std/os/posix/consts.k --type-check-only --target aarch64-unknown-freebsd --emit-headers %t/h
// RUN: %kcc --target=aarch64-unknown-freebsd -std=c++20 -fsyntax-only -I %t/h -I %S/../../../../Lib/std/os/include %t/posix.cpp
// RUN: python3 %S/../../../../Scripts/std_os_consts.py oracle %S/../../../../Lib/std/os/freebsd/consts.k -o %t/freebsd.cpp
// RUN: %kairo %S/../../../../Lib/std/os/freebsd/consts.k --type-check-only --target aarch64-unknown-freebsd --emit-headers %t/h
// RUN: %kcc --target=aarch64-unknown-freebsd -std=c++20 -fsyntax-only -I %t/h -I %S/../../../../Lib/std/os/include %t/freebsd.cpp
// RUN: %kairo %S/../../../../Tests/std/os/posix/smoke.k --target aarch64-unknown-freebsd -o %t/posix.exe
// RUN: %kairo %S/smoke.k --target aarch64-unknown-freebsd -o %t/freebsd.exe
