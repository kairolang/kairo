// A C macro and the declarations beside it come from the same headers, so a
// buffer size macro agrees with the struct it sizes in every file: f1
// imports buf.h alone, f2 defines BIG first. In the shared header set both
// files see the 64-byte branch.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: cd %S/inputs/consistency && %kairo main.k -o %t.exe
// RUN: %t.exe; test $? -eq 11
