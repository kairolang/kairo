// Two constructors that both reach their parameters through the record's
// parameter stay ambiguous: neither is more specialized than the other.
class <T> Pr {
    pub fn Pr(self, a: T, b: i32) { }
    pub fn Pr(self, a: i32, b: T) { }
}

fn main() -> i32 {
    var p = Pr(1, 2)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s
// CHECK: error [SC064E]: call to 'Pr' is ambiguous
