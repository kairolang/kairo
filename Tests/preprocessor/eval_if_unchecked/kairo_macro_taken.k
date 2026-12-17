// A name a Kairo macro defines makes the condition true: the branch is taken
// and an @unchecked import in it is checked like any live one.

macro ON!() { 1 }

@unchecked eval if defined!(ON) {
    import m::bad::oops
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: kairo_macro_taken.k:7:5: error [R011E]: failed to resolve import path 'm::bad::oops'
