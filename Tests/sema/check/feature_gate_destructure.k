// Destructuring a struct by field name and a tuple's positional form are both
// lowered: neither is reported as not yet supported.

struct P { var x: i32  var y: i32 }

fn by_name(p: P) -> i32 {
    var {x, y} = p
// DIAG-NOT: error [SC116E]: destructuring a struct by field name
    return x + y
}

fn by_position(t: (i32, i32)) -> i32 {
    var (a, b) = t
    return a + b
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty --implicit-check-not="error ["
