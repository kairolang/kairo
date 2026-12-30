// A C++ call that deduces the type arguments of a generic eval(maybe) function
// is a constant expression, as the call that spells them is

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: %kcc -std=c++20 %S/inputs/eval_maybe_deduced/main.cpp -o %t.d/app20
// RUN: %t.d/app20
// RUN: %kcc -std=c++23 %S/inputs/eval_maybe_deduced/main.cpp -o %t.d/app23
// RUN: %t.d/app23

// RUN: not %kcc -std=c++23 -DNOT_EVAL -fsyntax-only %S/inputs/eval_maybe_deduced/main.cpp 2>&1 | %FileCheck %s
// CHECK: main.cpp:11:{{[0-9]+}}: error {{.*}}static assertion expression is not an integral constant expression
