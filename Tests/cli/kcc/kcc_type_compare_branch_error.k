// A mistake in a branch that compares types, in a .k file that a C++ file
// includes: it is printed at its line, and nothing is left beside the C++ file

pub fn two(a: i32, b: i32) -> i32 { return a + b }

pub fn <T> count(x: T) -> i32 {
    eval if typeof x != i32 {
        return 0
    } else {
        // CHECK: :[[@LINE+1]]:{{[0-9]+}}: error [SC001E]: this expression does not type-check
        two(x, 1)
        return 1
    }
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: echo '#include "kcc_type_compare_branch_error.k"' > %t.d/use.cc
// RUN: echo 'int f() { return kcc_type_compare_branch_error::two(1, 2); }' >> %t.d/use.cc
// RUN: { %kcc -I %S -c %t.d/use.cc -o %t.d/use.o 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="nternal"
// RUN: not %kcc -I %S -c %t.d/use.cc -o %t.d/use.o
// RUN: ls %t.d | %FileCheck %s --check-prefix=LEFT
// LEFT-NOT: {{.}}
// LEFT: use.cc
// LEFT-NOT: {{.}}
