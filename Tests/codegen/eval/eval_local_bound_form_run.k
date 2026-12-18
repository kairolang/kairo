// An eval local whose initializer needs a binding form (a division, or an
// operator on a `: type` operand) is still a constant: the form is a lambda
// called on the spot there, not a statement expression.

import std::io::println

fn <eval Y: i32> typed() -> i32 {
    eval W: i32 = Y / Y + 3 - Y
    return W
}

fn <T: type, eval Y: T> duck() -> T {
    eval W: T = Y * Y
    return W
}

fn main() {
    println(f"{typed<3>()} {duck<i32, 3>()}")
}

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo -fduck-generics %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 1 9
