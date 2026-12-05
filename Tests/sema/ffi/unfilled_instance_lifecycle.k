// `Box<*K>` with K's own file in error: no header set can spell `*K`, so
// clang never fills the instance and its lifecycle facts stay open. This
// file has no error of its own and reaches the checks, where `@destroy`
// asks Holder's layout facts. Open facts from an unfilled instance are
// read as open: only K's error is reported, with no internal error.

import k::*
ffi "c++" import "box.h"

class Holder {
    var b: Box<*K>
    fn op finally (self) { }
}

fn main() -> i32 {
    var *p = @create Holder()
    @destroy p
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo -I %S/inputs/unfilled_instance_lifecycle %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not='error [' --implicit-check-not='Internal Compiler Error'
// CHECK: k.k:2:16: error [R021E]: unknown type name 'NoSuchType'
