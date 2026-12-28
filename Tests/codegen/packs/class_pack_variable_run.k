// A variable goes to a parameter of a class's pack as a copy, where the class's
// arguments depend on a type parameter of the function around the call, and the
// variable is used again after it.
//
// XFAIL: *
// The argument is passed as the variable itself, which an element of the pack
// does not bind to. With 'Seq<i32>', or as the last use of the variable, the
// call compiles.

import std::io

class <...E> Seq {
    pub fn Seq(self) { }
    pub static fn count(...xs: E) -> i32 {
        var n: i32 = 0
        eval for x in xs { n += 1 }
        return n
    }

    pub fn add(self, ...xs: E) -> i32 { return Seq<E...>::count(xs...) }
}

fn <T impl Copyable> both(a: T) -> T {
    var s = Seq<T, T>()
    io::println(f"{Seq<T>::count(a)} {s.add(a, a)}")
    return a
}

fn main() -> i32 {
    io::println(f"{both(5)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK:      1 2
// CHECK-NEXT: 5
