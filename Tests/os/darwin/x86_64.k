// os on macOS x86_64: the shim compiles alone (its static_asserts
// included), every constant of os::posix and os::darwin has the
// value clang gives the same macro, and one call from each group of both
// modules links. No runner for this system exists here: smoke.k beside
// this file and posix/smoke.k run and exit 0 on the system itself.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, sysroot-x86_64-macosx
// RUN: rm -rf %t && mkdir -p %t
// RUN: echo '#include "kos/darwin.hh"' | %kcc --target=x86_64-apple-macosx -x c++ -std=c++20 -fsyntax-only -I %S/../../../Lib/os/include -
// RUN: python3 %S/../../../Scripts/os_consts.py oracle %S/../../../Lib/os/posix/consts.k -o %t/posix.cpp
// RUN: %kairo %S/../../../Lib/os/posix/consts.k --type-check-only --target x86_64-apple-macosx --emit-headers %t/h
// RUN: %kcc --target=x86_64-apple-macosx -std=c++20 -fsyntax-only -I %t/h -I %S/../../../Lib/os/include %t/posix.cpp
// RUN: python3 %S/../../../Scripts/os_consts.py oracle %S/../../../Lib/os/darwin/consts.k -o %t/darwin.cpp
// RUN: %kairo %S/../../../Lib/os/darwin/consts.k --type-check-only --target x86_64-apple-macosx --emit-headers %t/h
// RUN: %kcc --target=x86_64-apple-macosx -std=c++20 -fsyntax-only -I %t/h -I %S/../../../Lib/os/include %t/darwin.cpp
// RUN: %kairo %S/../../../Tests/os/posix/smoke.k --target x86_64-apple-macosx -o %t/posix.exe
// RUN: %kairo %S/smoke.k --target x86_64-apple-macosx -o %t/darwin.exe
