// A function marked `@must_use` in an imported module warns at a call that
// drops its result, as a local one does.

import self::lib::api::{
    Box,
    load,
    quiet,
}

fn main() -> i32 {
    var b = Box()
    load()
    b.bump()
    quiet()
    var _ = load()
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not=SC268W
// CHECK: must_use_call.k:12:5: warning [SC268W]: the result of 'load' is dropped, and 'load' is marked '@must_use'
// CHECK: must_use_call.k:13:5: warning [SC268W]: the result of 'bump' is dropped, and 'bump' is marked '@must_use'
