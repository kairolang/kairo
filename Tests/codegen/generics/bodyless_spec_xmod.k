// A generic function and a member template of a class that is not generic,
// with no body of their own, specialized in another module: a TU that calls
// them without importing that module runs the specializations, and its uses
// are no error.

// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: cd %S/inputs/bodyless_spec_xmod && { %kairo main.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: cd %S/inputs/bodyless_spec_xmod && %kairo main.k -o %t.d/main --cache-dir %t.d/c
// RUN: %t.d/main
