// `assert static` is retired: S001E with a fix-it that rewrites the two
// words to `eval assert`. The rest parses as an eval assert, so nothing
// cascades. `eval assert` and the run-time `assert` still compile.

eval assert sizeof i32 == 4, "i32 is four bytes"

fn f(x: i32) {
    assert x > 0
    eval assert sizeof i64 == 8
    assert static sizeof i16 == 2, "i16 is two bytes"
}

assert static sizeof u8 == 1

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: assert_static_retired.k:10:5: error [S001E]: 'assert static' is not a statement: write 'eval assert'
// CHECK-NEXT: fix-it:{{.*}}:{10:5-10:18}:"eval assert"
// CHECK: assert_static_retired.k:13:1: error [S001E]: 'assert static' is not a statement: write 'eval assert'
// CHECK-NEXT: fix-it:{{.*}}:{13:1-13:14}:"eval assert"
// CHECK-NOT: error
