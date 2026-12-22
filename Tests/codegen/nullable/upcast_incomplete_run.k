// A nullable pointer to a derived class becomes a nullable base pointer in a
// file that names the derived class only through a function's return type. The
// conversion needs the whole class: it moves the address, and keeps null.
// CHECK: 7 -1 true 7 7 -1

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: cd %S/inputs/upcast_incomplete && %kairo main.k -o %t.d/a.exe --cache-dir %t.d/kc
// RUN: %t.d/a.exe | %FileCheck %s
