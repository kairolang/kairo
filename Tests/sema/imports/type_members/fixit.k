// The fix-it removes the `::*`, which binds the type.

import a::Col::*

fn main() -> i32 {
    return 0
}

// RUN: { %kairo %s -I %S/inputs --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: fixit.k:3:{{[0-9]+}}: error [R001E]
// CHECK: fix-it:"{{.*}}fixit.k":{3:14-3:17}:""
