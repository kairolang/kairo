// os on macOS arm64e: the shim compiles alone (its static_asserts
// included), every constant of os::posix and os::darwin has the
// value clang gives the same macro, and one call from each group of both
// modules compiles. No runner for this system exists here: smoke.k beside
// this file and posix/smoke.k run and exit 0 on the system itself.
// The bundled linker rejects the signed data pointers in an arm64e libc++.a,
// so arm64e programs do not link: the calls are compiled to objects.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, sysroot-arm64e-macosx
// RUN: rm -rf %t && mkdir -p %t
// RUN: echo '#include "darwin.hh"' | %kcc --target=arm64e-apple-macosx -x c++ -std=c++20 -fsyntax-only -I %S/../../../Lib/os/include -
// RUN: python3 %S/../../../Scripts/os_gen.py oracle --family posix --target arm64e-apple-macosx --tmp %t --kairo %kairo_bin
// RUN: python3 %S/../../../Scripts/os_gen.py oracle --family darwin --target arm64e-apple-macosx --tmp %t --kairo %kairo_bin
// RUN: %kairo %S/../../../Tests/os/posix/smoke.k --target arm64e-apple-macosx -c -o %t/posix.o
// RUN: %kairo %S/smoke.k --target arm64e-apple-macosx -c -o %t/darwin.o
