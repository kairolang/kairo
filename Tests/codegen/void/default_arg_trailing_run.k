// A trailing `void` parameter with a default, the shape `fn f(a: void = ())`
// called as `f()`. The call itself lowers as in default_arg_run.k; the
// declaration carries no backend default argument for the `void` parameter
// or any parameter before it.

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines

import std::io::*

var trace: i32 = 0

fn bump() {
    trace = trace + 1
}

fn f(a: void = ()) -> i32 {
    return 7
}

fn g(a: void = bump(), b: i32 = 1) -> i32 {
    return b
}

class S {
    fn m(self, a: void = ()) -> i32 {
        return 3
    }
}

fn main() -> i32 {
    var s = S()
    println(f"{f()} {g()} {g((), 5)} {s.m()} {trace}")
    // CHECK: 7 1 5 3 1
    return 0
}
