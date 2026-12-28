// An untyped number in braces of a generic body, where a C++ file makes the
// instance and the field of the specialization is a C++ class or union: it takes
// it through a constructor that converts, and never through an explicit one.
// `std::vector<int>` does not become seven zeros.
fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: %kcc %S/inputs/generic_braces_number/main.cpp -o %t.d/app
// RUN: %t.d/app | %FileCheck %s --match-full-lines
// RUN: not %kcc -fsyntax-only -DVECTOR %S/inputs/generic_braces_number/main.cpp 2>&1 | %FileCheck %s --check-prefix=VECTOR
// RUN: not %kcc -fsyntax-only -DEXPLICIT %S/inputs/generic_braces_number/main.cpp 2>&1 | %FileCheck %s --check-prefix=WHOLE
// RUN: not %kcc -fsyntax-only -DFRACTION %S/inputs/generic_braces_number/main.cpp 2>&1 | %FileCheck %s --check-prefix=FRACTION
// CHECK:      f256 7 0.5
// CHECK-NEXT: long 7
// CHECK-NEXT: implicit 7 0.5 3
// CHECK-NEXT: union 7 0.5 3
// CHECK-NEXT: converts 1 -0.5 3
// CHECK-NEXT: f256 1 -0.5
// CHECK-NEXT: both 7
// VECTOR: error [CL001E]: static assertion failed{{.*}}'__kairo_named_fits<std::vector<int{{.*}}_int<{{.*}} has no room for the value its braces give it
// WHOLE: error [CL001E]: static assertion failed{{.*}}'__kairo_named_fits<Explicit, {{.*}}_int<{{.*}} has no room for the value its braces give it
// FRACTION: error [CL001E]: static assertion failed{{.*}}'__kairo_named_fits<Explicit, {{.*}}_frac<{{.*}} has no room for the value its braces give it
