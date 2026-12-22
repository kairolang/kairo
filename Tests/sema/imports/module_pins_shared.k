// Several files may pin one module path. A bare `module a::b` as the first
// declaration of a file other than a module.k makes `a::b` that file's module
// path, with no file-name segment, and `import a::b` loads every file of the
// root that pins it: inputs/module_pins_shared/basic_a.k and basic_b.k are
// both `clang::basic`, one C++ namespace.
//
// main.k reaches the module three ways: a plain import binds one handle to
// both files, a braced item and a symbol path take each name from the file
// that declares it. wild.k takes every name of both files. basic_b.k imports
// its own path and gets basic_a.k.
//
// Each pinned file writes its own header, clang/basic.<file stem>.k.hh, and
// C++ code that includes both calls into `clang::basic`.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: cd %S/inputs/module_pins_shared && %kairo main.k --type-check-only
// RUN: cd %S/inputs/module_pins_shared && %kairo wild.k --type-check-only
// RUN: cd %S/inputs/module_pins_shared && %kairo basic_a.k --type-check-only
//
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: rm -f %t.exe
// RUN: cd %S/inputs/module_pins_shared && %kairo main.k -o %t.exe --cache-dir %t.d/cache
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// OUT: 42 40
//
// RUN: cd %S/inputs/module_pins_shared && %kairo main.k --type-check-only --emit-headers %t.d/h
// RUN: %FileCheck %s --check-prefix=HA --input-file=%t.d/h/clang/basic.basic_a.k.hh
// HA: namespace clang::basic {
// HA: from_a()
// RUN: %FileCheck %s --check-prefix=HB --input-file=%t.d/h/clang/basic.basic_b.k.hh
// HB: namespace clang::basic {
// HB: from_b()
// RUN: printf '#include "clang/basic.basic_a.k.hh"\n#include "clang/basic.basic_b.k.hh"\nint f() { return clang::basic::from_a() + clang::basic::from_b(); }\n' > %t.d/use.cc
// RUN: %clangxx -std=c++23 -fsyntax-only -I %t.d/h -I %S/../../../Lib %t.d/use.cc
