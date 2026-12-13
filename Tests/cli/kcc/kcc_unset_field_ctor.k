// A record that declares no constructor and leaves a field unset (a safe
// pointer or a `bool` with no initializer, a record of those, or such a
// base) has no default constructor in C++: `R r;` and `R r{}` do not
// compile, so C++ cannot build one with a safe pointer null. C++ builds
// it through the constructor that takes every part that may stay unset,
// a base whole and then each field in order, and the values reach Kairo.
// Kairo code still builds it with `var r: R`, `R()` and braces.
fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: %kcc %S/inputs/unset_field_ctor/main.cpp -o %t.d/app 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: %t.d/app | %FileCheck %s --match-full-lines
// RUN: not %kcc -fsyntax-only %S/inputs/unset_field_ctor/no_default.cpp 2>&1 | %FileCheck %s --check-prefix=NODEF
// QUIET-NOT: {{error|warning}}
// CHECK:      [C++] 5 1 7
// CHECK-NEXT: [C++] read 12
// CHECK-NEXT: [C++] holder 0 0 1
// CHECK-NEXT: [C++] kid 1 3
// CHECK-NEXT: [Kairo] 32
// CHECK-EMPTY:
// NODEF-DAG: no_default.cpp:3:10: error [CL001E]: no matching constructor for initialization of 'rec::Rec'
// NODEF-DAG: no_default.cpp:4:10: error [CL001E]: no matching constructor for initialization of 'rec::Rec'
// NODEF-DAG: no_default.cpp:5:10: error [CL001E]: no matching constructor for initialization of 'rec::Kid'
// NODEF-DAG: no_default.cpp:6:10: error [CL001E]: no matching constructor for initialization of 'rec::Box'
