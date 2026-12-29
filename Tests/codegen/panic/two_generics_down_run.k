// A unit calls a generic of another module that calls a second one, which
// catches what a third raises. Only the first is named in the calling unit
// (inputs/two_generics_down/ub.k): clang still instantiates all three there,
// and reads the type id of the error in the third. The program returns 2

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe %t.o2 %t.o2.exe
// RUN: cd %S/inputs/two_generics_down && %kairo main.k -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 2
// RUN: cd %S/inputs/two_generics_down && %kairo main.k -O2 -o %t.o2.exe --cache-dir %t.o2
// RUN: %t.o2.exe; test $? -eq 2
