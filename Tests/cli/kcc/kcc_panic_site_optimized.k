// The place of a panic, asked for in C++, is the same at every optimization
// level: the linker drops unused sections from an optimized program, and the
// table of the places is no unused one

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: %kcc -O0 %S/inputs/panic_site/site_main.cpp -o %t.d/plain
// RUN: %t.d/plain | %FileCheck %s --match-full-lines
// RUN: %kcc -O2 %S/inputs/panic_site/site_main.cpp -o %t.d/optimized
// RUN: %t.d/optimized | %FileCheck %s --match-full-lines
// CHECK: line 7, file known
