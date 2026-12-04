// An imported overload set is ranked as C++ ranks it, where a literal's
// value never picks the overload: 70000 does not fit _Float16 and 1e40 does
// not fit float, yet both calls stay ambiguous, as clang has them. A float
// literal to C++ is a double whatever its value, so sqrt(1e400) still takes
// the double overload and the literal is reported there.
ffi "c++" import "cxx_float_literal_overload_fit.h"
ffi "c++" import "cmath"

fn main() -> i32 {
    var a = g(70000)
    var b = w(1e40)
    var c = cxx::std::sqrt(1e400)
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
// CHECK: cxx_float_literal_overload_fit.k:10:13: error [SC064E]: call to 'g' is ambiguous
// CHECK: cxx_float_literal_overload_fit.k:11:13: error [SC064E]: call to 'w' is ambiguous
// CHECK: cxx_float_literal_overload_fit.k:12:28: error [SC075E]: literal '1e400' does not fit in 'f64': it rounds to infinity
