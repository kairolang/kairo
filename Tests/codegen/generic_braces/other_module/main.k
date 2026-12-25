// The instances are made in another module than the generic body and the
// record, of a type that body never saw. Each value is in the field of its
// name in both.

import Lb::Rec::{
    F,
    build,
}
import std::io::println

struct Mine { var k: i32 = 0 }

fn <T> here(p: T) -> F<T> {
    return F<T> { a: 1, b: 2 }
}

fn main() -> i32 {
    var m = Mine { k: 1 }
    var h = build(&m)
    println(f"partial {h.a} {h.b}")
    var i = here(&m)
    println(f"own body {i.a} {i.b}")
    var g = build(m)
    println(f"primary {g.a} {g.b}")
    return 0
}

// OUT: partial 1 2
// OUT-NEXT: own body 1 2
// OUT-NEXT: primary 1 2

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
