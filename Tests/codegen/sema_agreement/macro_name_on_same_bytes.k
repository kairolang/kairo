// A macro's declaration can have more tokens than the invocation has bytes, so
// its name can sit on bytes after it. The Sema agreement pass does not take
// those bytes for the place the function is written when they spell its name:
// the comment under each invocation is full of them, and no call has a finding

import std::io::println

macro make_f!(T, n) {
    fn f(v: T) -> i32 {
        var a = v as i32
        return a + n
    }
}

make_f!(u8, 1)
// f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f
// f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f
// f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f
make_f!(u16, 2)
//  f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f
//  f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f
//  f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f f

fn main() -> i32 {
    println(f"{f(10 as u8)} {f(20 as u16)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
//
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe -fsema-agreement --sema-agreement-summary --no-cache 2>&1 | %FileCheck %s --implicit-check-not=I012W
// CHECK: kairo: sema agreement: 0 finding(s)
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// OUT: 11 22
