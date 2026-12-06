// os on FreeBSD aarch64: the shim compiles alone (its static_asserts
// included), every constant of os::posix and os::freebsd has the
// value clang gives the same macro, and one call from each group of both
// modules links. No runner for this system exists here: smoke.k beside
// this file and posix/smoke.k run and exit 0 on the system itself.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, sysroot-aarch64-freebsd
// RUN: rm -rf %t && mkdir -p %t
// RUN: echo '#include "freebsd.hh"' | %kcc --target=aarch64-unknown-freebsd -x c++ -std=c++20 -fsyntax-only -I %S/../../../Lib/os/include -
// RUN: python3 %S/../../../Scripts/os_gen.py oracle --family posix --target aarch64-unknown-freebsd --tmp %t --kairo %kairo_bin
// RUN: python3 %S/../../../Scripts/os_gen.py oracle --family freebsd --target aarch64-unknown-freebsd --tmp %t --kairo %kairo_bin
// RUN: %kairo %S/../../../Tests/os/posix/smoke.k --target aarch64-unknown-freebsd -o %t/posix.exe
// RUN: %kairo %S/smoke.k --target aarch64-unknown-freebsd -o %t/freebsd.exe
