// `w.get().put(x, 2)` on a C++ template over a bounded U, where the requirement
// has type parameters of its own and only this file has the extensions.

ffi "c++" import "wrap.h"

import std::io
import self::put_rows::*

struct P {
    var a: i32
}

extend P impl Put {
    fn <V impl Show> put(const self, v: V, k: i32) -> i32 {
        return self.a * 100 + v.show() * 10 + k
    }

    fn <A impl Show, B impl Show> both(const self, k: i32, const a: A, b: B) -> i32 {
        return k * 1000 + a.show() * 100 + b.show() * 10 + self.a
    }
}

extend i32 impl Show {
    fn show(const self) -> i32 {
        return self
    }
}

fn main() -> i32 {
    var w = Wrap<P>(P { a: 4 })
    std::println(f"{inferred(w, 5)} {inferred<P, i32>(w, 6)} {two(w, 3)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 452 462 1374
