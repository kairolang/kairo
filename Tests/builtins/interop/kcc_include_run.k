// A C++ file that `#include`s a Kairo module of the two-word library
// (string, `[T]`, `{K: V}`, `{T}`, a slice view, std), built and linked by
// kcc on that library.

// --- lit wiring ---
// REQUIRES: kcc
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: env KAIRO_NO_CACHE=0 %kcc -std=c++23 -c %S/inputs/kcc_include/host.cc -o %t.d/host.o
// RUN: env KAIRO_NO_CACHE=0 %kcc -c %S/inputs/kcc_include/coll.k -o %t.d/coll.o
// RUN: env KAIRO_NO_CACHE=0 %kcc %t.d/host.o %t.d/coll.o -o %t.d/app
// RUN: %t.d/app
