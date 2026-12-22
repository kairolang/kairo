// Float `+ - * /` in a constant expression runs on the eval float routines
// (a zero divisor gives the infinity it gives at run time), and the
// program gets those routines without the lane helpers. In a duck generic
// body the operator has no type of its own: the operands' type parameter
// decides that the routines are needed.

import std::io

eval ZERO: f64 = 0.0
eval PINF: f64 = 1.0 / ZERO

fn <T: type> twice(v: T) -> T {
    eval H: T = T()
    return v + eval (H + H)
}

fn main() -> i32 {
    io::println(f"{PINF} {twice<i32>(1)} {twice<f64>(2.5)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// A Windows std::io uses lanes itself (its text conversion), so the preamble
// is read for a Linux target there.
// RUN: %kairo %s -fduck-generics %if host-windows %{--target=x86_64-unknown-linux-gnu%} --type-check-only --print-cxx | %FileCheck %s
// CHECK: __kairo_lfop
// RUN: %kairo %s -fduck-generics %if host-windows %{--target=x86_64-unknown-linux-gnu%} --type-check-only --print-cxx | %FileCheck %s --check-prefix=NOLANE
// NOLANE-NOT: {{__kairo_l(v|m|q|ql|vop|sfsqrt|fcmp)[ <(]}}
// RUN: rm -f %t.exe
// RUN: %kairo %s -fduck-generics -o %t.exe
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// OUT: inf 1 2.5
