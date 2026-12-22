// Two files of one pinned module generate no name twice, though both write
// into one namespace (inputs/module_pins_shared_names): a class declared in a
// function body at one line and column of each, overloads of one name whose
// defaults are for parameters of one name, and an `extend` of one type. Each
// file's own is used, and C++ code can include both files' headers.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: rm -f %t.exe
// RUN: cd %S/inputs/module_pins_shared_names && %kairo main.k -o %t.exe --cache-dir %t.d/cache
// RUN: %t.exe | %FileCheck %s
// CHECK: 1 2
// CHECK-NEXT: 11 21
// CHECK-NEXT: 101 201
//
// RUN: cd %S/inputs/module_pins_shared_names && %kairo main.k --type-check-only --emit-headers %t.d/h
// RUN: printf '#include "names.names_a.k.hh"\n#include "names.names_b.k.hh"\nint f() { return names::local_a() + names::local_b(); }\n' > %t.d/use.cc
// RUN: %clangxx -std=c++23 -fsyntax-only -I %t.d/h -I %S/../../../Lib %t.d/use.cc
