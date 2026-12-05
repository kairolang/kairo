// A `::`-qualified generic function named with explicit arguments, the last
// a qualified generic type closing with `>>` at the end of the line, is a
// function value, not `lib::pick < i32, ...` (S052E at the `i32`). The
// spaced `> >` spelling always parsed; both must type and run the same.

module lib {
    pub class <T> Box {
        pub var v: T
    }

    pub fn <T, U> pick(a: T) -> T {
        return a
    }
}

import std::io

fn main() -> i32 {
    var f = lib::pick<i32, lib::Box<i32>>
    var g = lib::pick<i32, lib::Box<lib::Box<i32>>>
    var h = lib::pick<i32, lib::Box<i32> >
    var n = f(40) + g(1) + h(1)
    io::println(f"{n}")
    return n - 42
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 42
