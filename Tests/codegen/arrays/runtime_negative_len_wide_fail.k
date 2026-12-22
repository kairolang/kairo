// A negative extent whose magnitude does not fit usize is reported as below
// the usize range, never as the small number its low bits spell.
// REQUIRES: sysroot-i686-linux-musl, run-i686-linux-musl
// RUN: rm -f %t.exe
// RUN: %kairo %s --target=i686-linux-musl -o %t.exe
// RUN: not --crash %t.exe 2>&1 | %FileCheck %s
// CHECK: array length below -4294967295 is negative

import std::io

@no_inline
fn len_of(x: i64) -> i64 {
    return x
}

fn main() -> i32 {
    var a: [u8; len_of(-4294967301)]
    io::println(f"{a.size()}")
    return 0
}
