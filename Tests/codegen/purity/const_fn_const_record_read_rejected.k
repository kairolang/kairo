// A const function still may not read a `const` record parameter: it is
// passed as `const T&`, the caller's memory.

class Big {
    var a: i32 = 1
}

fn first(const p: Big) const -> i32 {
    return p.a
}

fn main() -> i32 {
    var b = Big()
    return first(b) - 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: SC200E
// CHECK: passed by reference
