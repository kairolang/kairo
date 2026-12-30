// Braces on a record nested in a generic class, in a body where the class is
// still generic: one that keeps a field unset, one that declares a
// constructor and one that does neither. The same braces from outside, at a
// concrete type, are the control.

import std::io::println

class <T> Outer {
    pub struct Unset { var a: i32 = 0; var p: *T; var b: i32 = 0 }

    pub struct Ctor {
        var a: i32 = 0
        var b: i32 = 0
        fn Ctor(self, n: i32) {
            self.a = n
        }
    }

    pub struct Plain { var a: i32 = 0; var b: i32 = 0 }

    pub var p: *T

    fn Outer(self, p: *T) {
        self.p = p
    }

    fn unset(const self) -> Self::Unset {
        return Self::Unset { a: 1, p: self.p, b: 2 }
    }

    fn ctor(const self) -> Self::Ctor {
        return Self::Ctor { a: 3, b: 4 }
    }

    fn plain(const self) -> Self::Plain {
        return Self::Plain { a: 5, b: 6 }
    }
}

fn main() -> i32 {
    var i: i32 = 7
    var o      = Outer<i32>(&i)
    var u      = o.unset()
    println(f"unset {u.a} {*u.p} {u.b}")
    var c = o.ctor()
    println(f"ctor {c.a} {c.b}")
    var n = o.plain()
    println(f"plain {n.a} {n.b}")
    var d = Outer<i32>::Ctor { a: 8, b: 9 }
    println(f"outside {d.a} {d.b}")
    return 0
}

// OUT: unset 1 7 2
// OUT-NEXT: ctor 3 4
// OUT-NEXT: plain 5 6
// OUT-NEXT: outside 8 9

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
