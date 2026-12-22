// `*` over an enum or a class is R001E at the import, with a fix-it that
// drops it: there is no module's names to take. Inside a brace list too.

import a::Col::*
import a::Box::*
import a::inner::Deep::*
import a::Col::{*}

fn main() -> i32 {
    return 0
}

// RUN: { %kairo %s -I %S/inputs --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: reject.k:4:{{[0-9]+}}: error [R001E]: 'Col' is not a module, so '*' cannot import from it
// CHECK: reject.k:5:{{[0-9]+}}: error [R001E]: 'Box' is not a module, so '*' cannot import from it
// CHECK: reject.k:6:{{[0-9]+}}: error [R001E]: 'Deep' is not a module, so '*' cannot import from it
// CHECK: reject.k:7:{{[0-9]+}}: error [R001E]: 'Col' is not a module, so '*' cannot import from it
