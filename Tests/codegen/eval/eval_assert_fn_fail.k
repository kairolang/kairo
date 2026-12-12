// A false `eval assert` in a function body is a compile error at the
// assertion with its message, as the `assert static` spelling is.

fn main() -> i32 {
    eval assert sizeof i64 == 4, "i64 is four bytes"
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s
// CHECK: eval_assert_fn_fail.k:5:{{[0-9]+}}: error [CL001E]: static assertion failed{{.*}}: i64 is four bytes
