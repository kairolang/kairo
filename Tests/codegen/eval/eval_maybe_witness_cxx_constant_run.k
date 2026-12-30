// A generic Kairo function that is eval(maybe) calls its bound's methods through
// the interface's witness. The witness's member for an `eval(maybe) fn` is a
// constant expression wherever the method it calls is, so a C++ file can
// evaluate the function in a static_assert, over its own classes and over
// Kairo's

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d

// A class template of Kairo's over a C++ class and over double
// RUN: %kcc -std=c++23 %S/inputs/eval_maybe_witness/secant_main.cpp -o %t.d/secant
// RUN: %t.d/secant | %FileCheck %s --match-full-lines
// CHECK: 0 +1i
// CHECK-NEXT: 1.259921

// Every other form of the member, in both standards an include may use
// RUN: %kcc -std=c++20 %S/inputs/eval_maybe_witness/forms.cpp -o %t.d/forms20
// RUN: %t.d/forms20
// RUN: %kcc -std=c++23 %S/inputs/eval_maybe_witness/forms.cpp -o %t.d/forms23
// RUN: %t.d/forms23

// A requirement that is not eval gives no constant
// RUN: not %kcc -std=c++23 -DNOT_EVAL -fsyntax-only %S/inputs/eval_maybe_witness/forms.cpp 2>&1 | %FileCheck %s --check-prefix=PLAIN
// PLAIN-NOT: error
// PLAIN: forms.cpp:37:{{[0-9]+}}: error {{.*}}static assertion expression is not an integral constant expression

// A plain method, or one whose panic result is widened, meets the same
// requirement: the member over it is not declared constexpr, which C++20
// refuses for a function that is never constant
// RUN: %kcc -std=c++20 %S/inputs/eval_maybe_witness/plain.cpp -o %t.d/plain20
// RUN: %t.d/plain20
// RUN: %kcc -std=c++23 %S/inputs/eval_maybe_witness/plain.cpp -o %t.d/plain23
// RUN: %t.d/plain23
