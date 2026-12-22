// The conformance that gives a bound-only parameter is an extension written in
// another file than the type and the interface.
// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S -o %t.exe
// RUN: %t.exe | %FileCheck %s

import ext
import std::io
import types::{
    Far,
    To,
}

fn <T impl To<U>, U> take(x: T) -> U {
    return x.get()
}

fn main() -> i32 {
    var far = Far { n: 4 }
    io::println(f"{take(far)} {take<Far, i64>(far)}")
    // CHECK: 5 5
    return 0
}
