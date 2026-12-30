// two_generics_down_run.k with a destructor in each generic the panic passes:
// a `Held` is alive in all three when the third raises, and the error owns
// one too. Every object made or copied is destroyed exactly once before the
// call returns, whatever the number of copies
// (inputs/two_generics_down_dtor/main.k)

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe %t.o2 %t.o2.exe
// RUN: cd %S/inputs/two_generics_down_dtor && %kairo main.k -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// RUN: cd %S/inputs/two_generics_down_dtor && %kairo main.k -O2 -o %t.o2.exe --cache-dir %t.o2
// RUN: %t.o2.exe | %FileCheck %s
// CHECK: a: 7 made 4 once true
// CHECK-NEXT: b: 7 made 8 once true
