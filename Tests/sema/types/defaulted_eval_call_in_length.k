// An eval fn with a defaulted parameter, called without it in an array
// length or a generic value argument, type-checks: no internal error.
eval fn f(n: usize = 2) -> usize { return n }

class <eval N: usize> B { }

fn main() -> i32 {
    var a: [u8; f()]
    var b: B<f()>
    return a.size() as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only --error-format=basic 2>&1 | %FileCheck %s --allow-empty --implicit-check-not=error --implicit-check-not="Internal Compiler Error"
// CHECK-NOT: error
