// A default that breaks a bound is an error that names it, and a parameter
// with neither an argument nor a default is still not deduced.

interface Show {
    fn show(self) -> i32
}

class Mute {
    fn Mute(self) {}
}

fn <T, U impl Show = Mute> quiet(x: T) -> i32 = 0
fn <T, U = i32, V> lone(x: T) -> i32 = 0

fn main() -> i32 {
    var a = quiet(1)
    var b = lone(1)
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: call_default_errors.k:16:{{[0-9]+}}: error [SC162E]: 'Mute' does not conform to 'Show'
// CHECK-DAG: call_default_errors.k:17:13: error [SC063E]: no matching overload for call to 'lone'
// CHECK-DAG: 'V' is not deduced
