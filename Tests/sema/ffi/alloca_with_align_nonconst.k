// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s

fn <T> f(n: usize) {
    var p = __builtin_alloca_with_align(sizeof T, n * alignof T)
}

// CHECK: alloca_with_align_nonconst.k:4:{{[0-9]+}}: error [SC108E]: argument 2 of '__builtin_alloca_with_align' must be an integer constant
