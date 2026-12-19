// RUN: { %kairo %s --type-check-only --error-format=basic 2>&1 || true; } | %FileCheck %s
// A prefix range with an arithmetic bound is still an open range: outside a slice index it is rejected.
// CHECK: range_prefix_operand_open_err.k:6:13: error [SC085E]
fn main() -> i32 {
    var j: usize = 8
    var r = ..j - 1
    return 0
}
