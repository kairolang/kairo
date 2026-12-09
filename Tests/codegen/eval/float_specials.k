// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
//
// A float operation whose result is NaN or whose divisor is zero is
// evaluated at compile time as it runs, an infinity or a NaN, and is never
// refused (primitives.mdx: no crash, no trap): in an eval binding, an
// `eval fn` (compound assignment included), `eval e`, a function-body
// `eval if` and a requires predicate. A NaN is checked only as a NaN.

import std::io

eval ZERO: f64 = 0.0
eval NAN32: f32 = 0.0 / 0.0
eval PINF: f64 = 1.0 / ZERO
eval NINF: f64 = -1.0 / ZERO
eval DIFF: f64 = PINF - PINF
eval PROD: f64 = ZERO * PINF
eval PLUS: f32 = NAN32 + 1.0
eval NEGZ: f64 = -1.0 / PINF
eval HALF: f64 = 4.9406564584124654e-324 / 2.0
eval THREE: f64 = 4.9406564584124654e-324 * 3.0
eval BIG: f32 = 3.0e38 * 10.0

eval fn steps(x: f64) -> f64 {
    var r = x
    r /= 0.0
    r -= r
    return r
}

eval FROM_FN: f64 = steps(1.0)

fn needs_inf() -> i32 requires 1.0 / 0.0 > 1.0e308 {
    return 7
}

fn main() -> i32 {
    // CHECK: nan32 true
    io::println(f"nan32 {NAN32 != NAN32}")
    // CHECK: inf inf -inf
    io::println(f"inf {PINF} {NINF}")
    // CHECK: nan true true true true
    io::println(f"nan {DIFF != DIFF} {PROD != PROD} {PLUS != PLUS} {FROM_FN != FROM_FN}")
    // CHECK: zero -0 0 1.5e-323 inf
    io::println(f"zero {NEGZ} {HALF} {THREE} {BIG}")
    var e = eval (0.0 / 0.0)
    // CHECK: eval-expr true
    io::println(f"eval-expr {e != e}")
    eval if (1.0 / 0.0) > 1.0 {
        // CHECK: eval-if taken
        io::println("eval-if taken")
    }

    // CHECK: requires 7
    io::println(f"requires {needs_inf()}")
    return 0
}
