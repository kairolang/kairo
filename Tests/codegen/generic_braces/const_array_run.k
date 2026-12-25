// A const array field is given by braces in a generic body as any other is,
// also at an instance whose elements are zero-sized.

import std::io::println

struct Unit { }
struct <T> W { var w: T }

struct <T> R { var a: i32 = 3; const t: [T; 2] }
struct <T> R<W<T>> {
    var q: *T
    var a: i32 = 3
}

struct <T> C { var a: i32 = 3; const t: [T; 2] }
struct <T> C<W<T>> {
    var   a: i32    = 3
    const t: [T; 2]
    fn C(self, x: T) {
        self.t = [x, x]
    }
}

fn <T> of_r(x: T, y: T) -> R<T> {
    return R<T> { a: 1, t: [x, y] }
}

fn <T> of_c(x: T, y: T) -> C<T> {
    return C<T> { a: 2, t: [x, y] }
}

fn main() -> i32 {
    var r = of_r<Unit>(Unit { }, Unit { })
    var s = of_r<i32>(4, 5)
    println(f"{r.a} {s.a} {s.t[0]} {s.t[1]}")
    var u = of_c<Unit>(Unit { }, Unit { })
    var v = of_c<i32>(6, 7)
    println(f"{u.a} {v.a} {v.t[0]} {v.t[1]}")
    return 0
}

// OUT: 1 1 4 5
// OUT-NEXT: 2 2 6 7

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
