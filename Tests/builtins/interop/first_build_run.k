// The conversions of `string` and `[T]` to C++'s own types exist where the
// program's headers declare those types, whether or not the run also had to
// build the Kairo library: with an empty cache, a filled one and none

// --- lit wiring ---
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: cd %S/inputs/first_build
// RUN: env KAIRO_NO_CACHE=1 %kcc host.cc -o %t.d/none
// RUN: %t.d/none | %FileCheck %s
// RUN: env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/c %kcc host.cc -o %t.d/cold
// RUN: %t.d/cold | %FileCheck %s
// RUN: env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/c %kcc host.cc -o %t.d/warm
// RUN: %t.d/warm | %FileCheck %s
// RUN: rm -rf %t.d
// CHECK: there and back, 6, 3
