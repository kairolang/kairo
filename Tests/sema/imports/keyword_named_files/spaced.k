// A path keyword is a name only when `::` starts where it ends. With space
// between, `thread ::m::f()` stays the thread expression over a rooted path.

module m {
    pub fn f() -> i32 { return 1 }
}

fn g() -> i32 {
    var t = thread ::m::f()
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: spaced.k:9:13: error [SC116E]: a 'thread' expression is not yet supported
