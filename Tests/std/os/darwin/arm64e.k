// std::os on macOS arm64e: the shim compiles alone (its static_asserts
// included), every constant of std::os::posix and std::os::darwin has the
// value clang gives the same macro, and one call from each group of both
// modules compiles. No runner for this system exists here: smoke.k beside
// this file and posix/smoke.k run and exit 0 on the system itself.
// The bundled linker rejects the signed data pointers in an arm64e libc++.a,
// so arm64e programs do not link: the calls are compiled to objects.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, sysroot-arm64e-macosx
// RUN: rm -rf %t && mkdir -p %t
// RUN: echo '#include "kos/darwin.hh"' | %kcc --target=arm64e-apple-macosx -x c++ -std=c++20 -fsyntax-only -I %S/../../../../Lib/std/os/include -
// RUN: python3 %S/../../../../Scripts/std_os_consts.py oracle %S/../../../../Lib/std/os/posix/consts.k -o %t/posix.cpp
// RUN: %kairo %S/../../../../Lib/std/os/posix/consts.k --type-check-only --target arm64e-apple-macosx --emit-headers %t/h
// RUN: %kcc --target=arm64e-apple-macosx -std=c++20 -fsyntax-only -I %t/h -I %S/../../../../Lib/std/os/include %t/posix.cpp
// RUN: python3 %S/../../../../Scripts/std_os_consts.py oracle %S/../../../../Lib/std/os/darwin/consts.k -o %t/darwin.cpp
// RUN: %kairo %S/../../../../Lib/std/os/darwin/consts.k --type-check-only --target arm64e-apple-macosx --emit-headers %t/h
// RUN: %kcc --target=arm64e-apple-macosx -std=c++20 -fsyntax-only -I %t/h -I %S/../../../../Lib/std/os/include %t/darwin.cpp
// RUN: %kairo %S/../../../../Tests/std/os/posix/smoke.k --target arm64e-apple-macosx -c -o %t/posix.o
// RUN: %kairo %S/smoke.k --target arm64e-apple-macosx -c -o %t/darwin.o
