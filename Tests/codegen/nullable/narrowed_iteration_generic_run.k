// A generic body iterates and searches a proven nullable as its value: a
// nullable container of the body's own parameter, and a nullable of a type
// the body knows only by its bounds

import std::io::println

interface Seq {
    fn op in (const self, const x: i32) -> bool
}

class Two {
    pub var a: i32 = 0
    pub fn Two(self, a: i32) {
        self.a = a
    }
}

extend Two impl Seq {
    fn op in (const self, const x: i32) -> bool {
        return x == self.a
    }
}

fn <T impl Eq> show(xs: [T]?, want: T) {
    if !xs? {
        println("none")
        return
    }

    for x in xs {
        println(f"{x == want} {want in xs}")
    }
}

fn <S impl Seq> walk(s: S?) {
    if s? {
        println(f"{9 in s} {0 in s}")
    }
}

fn main() -> i32 {
    var v: [i32]? = [1, 2]
    show(v, 2)
    var none: [i32]? = null
    show(none, 2)
    var t: Two? = Two(9)
    walk(t)
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: false true
// CHECK-NEXT: true true
// CHECK-NEXT: none
// CHECK-NEXT: true false
// CHECK-NOT: {{.}}
