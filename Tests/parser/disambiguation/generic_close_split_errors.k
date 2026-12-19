// A `>=` that does not close a list stays an error where a type is required.
//
// RUN: { %kairo %s --type-check-only --error-format=basic 2>&1 || true; } | %FileCheck %s

struct <T> Box {
    var v: T
}

// CHECK: generic_close_split_errors.k:[[@LINE+1]]:{{[0-9]+}}: error
var x: Box<i32>>= 0
