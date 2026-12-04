// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
//
// A member of an unnamed namespace inside `lib` is a name of `lib` only: it
// is not found at the top level (C++ rejects `B` there too).
// anonymous_namespace.k: the names that are found.

ffi "c++" import "anonymous_namespace.h"

fn main() -> i32 {
    var y: B
    // CHECK: anonymous_namespace_errors.k:[[@LINE-1]]:12: error [R021E]: unknown type name 'B'
    return fb()
    // CHECK: anonymous_namespace_errors.k:[[@LINE-1]]:12: error [R020E]: use of undeclared identifier 'fb'
}
