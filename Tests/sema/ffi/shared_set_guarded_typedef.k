// Two headers each declare one typedef behind the same `#ifndef` guard. A
// file that imports only the second header gets the typedef, as its own
// parse of that header declares it, also when the build's header lists are
// parsed together and the first header's copy is the one that guard keeps.
// The first header's non-inline `a_base` stays defined by the file that
// imports it alone: the other file sees its names, and defines none of it.
// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.exe %t.d
// RUN: cd %S/inputs/shared_set_guarded_typedef && %kairo main.k --type-check-only 2>&1 | %FileCheck %s --allow-empty
// RUN: cd %S/inputs/shared_set_guarded_typedef && %kairo main.k --type-check-only -fno-shared-header-set 2>&1 | %FileCheck %s --allow-empty
// RUN: cd %S/inputs/shared_set_guarded_typedef && %kairo main.k -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 7
// CHECK-NOT: error
