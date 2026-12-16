// Only a safe and an unsafe constructor are told apart: two unsafe
// constructors with the same parameters are one member declared twice, beside
// a safe one or not.

class Twice {
    pub fn Twice(self, x: i32) { }
    pub fn Twice(self, x: i32) unsafe { }
    pub fn Twice(self, x: i32) unsafe { }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
// DIAG:      unsafe_ctor_pair_dup.k:8:9: error [R041E]: class member '<ctor>' cannot be redeclared
// DIAG-NEXT: unsafe_ctor_pair_dup.k:7:9: note [R041N]: previous declaration is here
