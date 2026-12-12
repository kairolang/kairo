// A false assertion in a record body is a compile error at the assertion,
// with its message; the size it reads is the complete record's.

struct Pair {
    var a: i32
    var b: i32
    eval assert sizeof Pair == 4, "Pair is four bytes"
}

fn main() -> i32 {
    var p = Pair{a: 1, b: 2}
    return p.a + p.b - 3
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: S048E
// CHECK: eval_assert_type_body_fail.k:7:{{[0-9]+}}: error [CL001E]: static assertion failed{{.*}}: Pair is four bytes
