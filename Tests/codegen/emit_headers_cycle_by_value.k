// Three modules that import each other (inputs/header_cycle_by_value: x.k,
// y.k, z.k), each holding a record of the next by value, so their headers
// sit in one include cycle. Whichever header a C++ file includes first, the
// others are written while it is still open: each header defines the
// records of the cycle its own definitions need, under one guard per
// record, and the headers compile in every order, plain and with #line
// directives. inputs/header_cycle is the two-module form, where b.k's
// Basket holds a.k's Apple and a.k only takes a Banana by value.
// The program itself builds and runs whatever order it imports the
// modules in.

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: cd %S/inputs/header_cycle_by_value && { %kairo top.k --type-check-only --emit-headers %t.d/plain 2>&1 || true; } | %FileCheck %s --check-prefix=WARN
// RUN: cd %S/inputs/header_cycle_by_value && { %kairo top.k --type-check-only --emit-headers %t.d/lines --emit-headers-line-directives 2>&1 || true; } | %FileCheck %s --check-prefix=WARN
// RUN: printf '#include "x.hh"\nint f() { return 0; }\n' > %t.d/x_first.cc
// RUN: printf '#include "y.hh"\nint f() { return 0; }\n' > %t.d/y_first.cc
// RUN: printf '#include "z.hh"\nint f() { return 0; }\n' > %t.d/z_first.cc
// RUN: printf '#include "z.hh"\n#include "y.hh"\n#include "x.hh"\n#include "top.hh"\nint f() { x::X1 a; z::Z2 b; return a.y.v + b.x.v; }\n' > %t.d/all.cc
// RUN: %clangxx -std=c++23 -fsyntax-only -I %t.d/plain -I %S/../../Lib %t.d/x_first.cc
// RUN: %clangxx -std=c++23 -fsyntax-only -I %t.d/plain -I %S/../../Lib %t.d/y_first.cc
// RUN: %clangxx -std=c++23 -fsyntax-only -I %t.d/plain -I %S/../../Lib %t.d/z_first.cc
// RUN: %clangxx -std=c++23 -fsyntax-only -I %t.d/plain -I %S/../../Lib %t.d/all.cc
// RUN: %clangxx -std=c++23 -fsyntax-only -I %t.d/lines -I %S/../../Lib %t.d/x_first.cc
// RUN: %clangxx -std=c++23 -fsyntax-only -I %t.d/lines -I %S/../../Lib %t.d/y_first.cc
// RUN: %clangxx -std=c++23 -fsyntax-only -I %t.d/lines -I %S/../../Lib %t.d/z_first.cc
// RUN: %clangxx -std=c++23 -fsyntax-only -I %t.d/lines -I %S/../../Lib %t.d/all.cc

// z.k's header defines x.k's X2 (its Z2 holds one) under the guard x.k's
// own header writes it under.
// RUN: %FileCheck %s --check-prefix=ZDECL < %t.d/plain/z.decl.hh
// RUN: %FileCheck %s --check-prefix=XDECL < %t.d/plain/x.decl.hh

// The two-module form, plain.
// RUN: cd %S/inputs/header_cycle && { %kairo top.k --type-check-only --emit-headers %t.d/apple 2>&1 || true; } | %FileCheck %s --check-prefix=WARN
// RUN: printf '#include "a.hh"\nint f() { return 0; }\n' > %t.d/a_first.cc
// RUN: printf '#include "b.hh"\nint f() { return 0; }\n' > %t.d/b_first.cc
// RUN: %clangxx -std=c++23 -fsyntax-only -I %t.d/apple -I %S/../../Lib %t.d/a_first.cc
// RUN: %clangxx -std=c++23 -fsyntax-only -I %t.d/apple -I %S/../../Lib %t.d/b_first.cc

// The program, imports in either order.
// RUN: rm -f %t.exe %t.zyx.exe
// RUN: cd %S/inputs/header_cycle_by_value && %kairo top.k -o %t.exe 2>/dev/null
// RUN: %t.exe; test $? -eq 9
// RUN: cd %S/inputs/header_cycle_by_value && %kairo top_zyx.k -o %t.zyx.exe 2>/dev/null
// RUN: %t.zyx.exe; test $? -eq 9

// WARN: warning [R058W]: import cycle

// ZDECL: #ifndef __KAIRO_DEF_{{.*}}X2
// ZDECL-NEXT: #define __KAIRO_DEF_{{.*}}X2
// ZDECL: struct X2 {
// ZDECL: struct Z2 {

// XDECL: #ifndef __KAIRO_DEF_{{.*}}X2
// XDECL-NEXT: #define __KAIRO_DEF_{{.*}}X2
// XDECL: struct X2 {
