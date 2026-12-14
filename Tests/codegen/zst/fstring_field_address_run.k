// A generic method's f-string hole on a field whose type is a parameter
// (the field may be zero-sized, so it is stored in its wrapper) prints the
// field itself: the address is the one the caller's concrete hole shows,
// never a copy's. Holds for a record, a zero-sized record, a record whose
// repr takes a mutable self, and the field after a zero-sized one.

import std::io::println

class Plain {
    pub var a: i32 = 1
}

class Empty {}

class Loud {
    pub var n: i32 = 7

    fn repr(self) -> string {
        self.n += 1
        return f"loud {self.n}"
    }
}

class <T> Box {
    pub var v: T

    fn Box(self, v: T) {
        self.v = v
    }

    fn text(self) -> string {
        return f"{self.v}"
    }
}

class <A, B> Pair {
    pub var a: A
    pub var b: B

    fn Pair(self, a: A, b: B) {
        self.a = a
        self.b = b
    }

    fn text(self) -> string {
        return f"{self.a}|{self.b}"
    }
}

fn main() -> i32 {
    var p = Box<Plain>(Plain())
    var e = Box<Empty>(Empty())
    var l = Box<Loud>(Loud())
    var q = Pair<Empty, Plain>(Empty(), Plain())
    println(f"plain {p.v}|{p.text()}")
    println(f"empty {e.v}|{e.text()}")
    println(f"loud {l.text()}|{l.text()}")
    println(f"pair {q.a}|{q.b}|{q.text()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      plain Plain @ [[P:0x[0-9a-f]+]]|Plain @ [[P]]
// CHECK-NEXT: empty Empty @ [[E:0x[0-9a-f]+]]|Empty @ [[E]]
// CHECK-NEXT: loud loud 8|loud 9
// CHECK-NEXT: pair Empty @ [[QA:0x[0-9a-f]+]]|Plain @ [[QB:0x[0-9a-f]+]]|Empty @ [[QA]]|Plain @ [[QB]]
