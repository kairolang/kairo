// A literal that fits every float candidate is not ordered by the fit: an
// integer literal at f16 and f32 stays ambiguous (SC064E). A lone candidate
// whose float the literal does not fit is still the one called, and the
// literal is reported there (SC075E), not the call. An f8 or f256 candidate
// is judged by its finite range: an f8 literal saturates (E4M3) or becomes
// inf (E5M2) and f256 literals are not range-checked, but neither may win an
// overload set on a value it does not hold, so these stay ambiguous.

fn g(x: f16) -> i32 { return 16 }
fn g(x: f32) -> i32 { return 32 }
fn n(x: f16) -> i32 { return 16 }
fn s(x: f8e4m3) -> i32 { return 4 }
fn s(x: f16) -> i32 { return 16 }
fn e(x: f8e5m2) -> i32 { return 5 }
fn e(x: f16) -> i32 { return 16 }
fn w(x: f256) -> i32 { return 256 }
fn w(x: f128) -> i32 { return 128 }

fn main() -> i32 {
    var a = g(100)
    var b = n(70000)
    var c = n(1e10)
    var d = s(70000)
    var f = s(1e10)
    var h = e(70000)
    var i = w(1e78914)
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
// CHECK: float_literal_overload_fit_reject.k:20:13: error [SC064E]: call to 'g' is ambiguous
// CHECK: float_literal_overload_fit_reject.k:21:15: error [SC075E]: literal '70000' does not fit in 'f16': it rounds to infinity
// CHECK: float_literal_overload_fit_reject.k:22:15: error [SC075E]: literal '1e10' does not fit in 'f16': it rounds to infinity
// CHECK: float_literal_overload_fit_reject.k:23:13: error [SC064E]: call to 's' is ambiguous
// CHECK: float_literal_overload_fit_reject.k:24:13: error [SC064E]: call to 's' is ambiguous
// CHECK: float_literal_overload_fit_reject.k:25:13: error [SC064E]: call to 'e' is ambiguous
// CHECK: float_literal_overload_fit_reject.k:26:13: error [SC064E]: call to 'w' is ambiguous
