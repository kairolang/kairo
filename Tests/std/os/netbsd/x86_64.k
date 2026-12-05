// std::os on NetBSD x86_64: the shim compiles alone (its static_asserts
// included), every constant of std::os::posix and std::os::netbsd has the
// value clang gives the same macro, and one call from each group of both
// modules links. No runner for this system exists here: smoke.k beside
// this file and posix/smoke.k run and exit 0 on the system itself.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, sysroot-x86_64-netbsd
// RUN: rm -rf %t && mkdir -p %t
// RUN: echo '#include "kos/netbsd.hh"' | %kcc --target=x86_64-unknown-netbsd -x c++ -std=c++20 -fsyntax-only -I %S/../../../../Lib/std/os/include -
// RUN: python3 %S/../../../../Scripts/std_os_consts.py oracle %S/../../../../Lib/std/os/posix/consts.k -o %t/posix.cpp
// RUN: %kairo %S/../../../../Lib/std/os/posix/consts.k --type-check-only --target x86_64-unknown-netbsd --emit-headers %t/h
// RUN: %kcc --target=x86_64-unknown-netbsd -std=c++20 -fsyntax-only -I %t/h -I %S/../../../../Lib/std/os/include %t/posix.cpp
// RUN: python3 %S/../../../../Scripts/std_os_consts.py oracle %S/../../../../Lib/std/os/netbsd/consts.k -o %t/netbsd.cpp
// RUN: %kairo %S/../../../../Lib/std/os/netbsd/consts.k --type-check-only --target x86_64-unknown-netbsd --emit-headers %t/h
// RUN: %kcc --target=x86_64-unknown-netbsd -std=c++20 -fsyntax-only -I %t/h -I %S/../../../../Lib/std/os/include %t/netbsd.cpp
// RUN: %kairo %S/../../../../Tests/std/os/posix/smoke.k --target x86_64-unknown-netbsd -o %t/posix.exe
// RUN: %kairo %S/smoke.k --target x86_64-unknown-netbsd -o %t/netbsd.exe
