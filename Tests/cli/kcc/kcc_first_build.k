// A run that has to build the Kairo library first compiles and links the
// program as one that finds the library in the cache, or that has no cache: a
// call takes the same overload of a C++ function, a C++ file sees the same
// names, and a program links beside a Kairo shared library. The second run of
// each pair finds what the first one stored

// --- lit wiring ---
// REQUIRES: kcc, default-sysroot
// UNSUPPORTED: host-windows
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: cd %S/inputs/first_build

// The header has the exact overload where SIZE_MAX is defined, which it is in
// every Kairo file
// RUN: env KAIRO_NO_CACHE=1 %kcc call.k -o %t.d/call0 && %t.d/call0 | %FileCheck %s --check-prefix=WIDTH
// RUN: env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/c1 %kcc call.k -o %t.d/call1 && %t.d/call1 | %FileCheck %s --check-prefix=WIDTH
// RUN: env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/c1 %kcc call.k -o %t.d/call2 && %t.d/call2 | %FileCheck %s --check-prefix=WIDTH
// RUN: env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/c2 %kcc -DINCLUDES_KAIRO over.cpp -o %t.d/host1 && %t.d/host1 | %FileCheck %s --check-prefix=WIDTH
// RUN: env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/c2 %kcc -DINCLUDES_KAIRO over.cpp -o %t.d/host2 && %t.d/host2 | %FileCheck %s --check-prefix=WIDTH
// RUN: env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/c3 %kcc -shared -fPIC over.k -o %t.d/libover.so
// RUN: env KAIRO_NO_CACHE=1 %kcc over.cpp %t.d/libover.so -Wl,-rpath,%t.d -o %t.d/shared
// RUN: %t.d/shared | %FileCheck %s --check-prefix=WIDTH
// RUN: env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/c3 %kcc -shared -fPIC over.k -o %t.d/libover.so
// RUN: %t.d/shared | %FileCheck %s --check-prefix=WIDTH
// WIDTH: width 64

// RUN: { env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/c4 %kcc names.cpp -o %t.d/names 2>&1; echo "exit $?"; } > %t.d/cold.txt
// RUN: { env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/c4 %kcc names.cpp -o %t.d/names 2>&1; echo "exit $?"; } > %t.d/warm.txt
// RUN: diff %t.d/cold.txt %t.d/warm.txt

// RUN: %kairo kit.k --shared -o %t.d/libkit.so --cache-dir %t.d/o
// RUN: env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/c5 %kcc own.k %t.d/libkit.so -Wl,-rpath,%t.d -o %t.d/own1 && %t.d/own1 | %FileCheck %s --check-prefix=OWN
// RUN: env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/c5 %kcc own.k %t.d/libkit.so -Wl,-rpath,%t.d -o %t.d/own2 && %t.d/own2 | %FileCheck %s --check-prefix=OWN
// OWN: 3 55
// RUN: rm -rf %t.d
