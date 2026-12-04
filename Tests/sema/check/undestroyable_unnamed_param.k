// An unnamed by-value parameter is checked like a named one: of a type
// that cannot be destroyed it is an error, worded without a name; of any
// other type it is fine, in a declaration, a redeclaration and an
// interface's operator.

class Pin {
    pub var n: i32 = 0
    fn Pin(self) { }
    fn op finally(self) = delete
}

fn takes(Pin)
fn takes(p: *Pin) { }

fn a(i32)
fn a(x: i32) -> void { }

interface Addable {
    fn op + (self, Self) -> Self
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: undestroyable_unnamed_param.k:12:10: error [SC001E]: an unnamed parameter takes a 'Pin' by value, which cannot be destroyed: its destructor is deleted
// CHECK-NOT: internal compiler error
// CHECK-NOT: error
