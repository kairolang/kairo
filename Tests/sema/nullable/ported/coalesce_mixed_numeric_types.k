// "Both sides must be the same underlying type" (nullables.mdx, Null
// coalescing). `a ?? 1.5` with `a: i32?` is rejected (SC033E, "have no common
// type") and not widened to `f64`, as `a ?? flag` with a `bool` right side is.
//

fn mixed(a: i32?) -> f64 {
    var v = a ?? 1.5 // expect: SC033E
    return v
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not='error [' --implicit-check-not='warning ['
// CHECK: coalesce_mixed_numeric_types.k:7:{{[0-9]+}}: error [SC033E]
