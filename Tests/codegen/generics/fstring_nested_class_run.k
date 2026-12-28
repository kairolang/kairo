// A generic body's f-string hole on a class nested in another class: the name
// its address print shows is declared where the outer class is complete. Each
// line prints the concrete hole, then the generic one, at the same object.

import std::io::println

class Outer {
    pub class Inner {
        pub var a: i32 = 1
        pub fn Inner(self) { }
    }

    pub class <T> Pair {
        pub var a: i32 = 1
        pub fn Pair(self) { }
    }

    pub var p: *Inner? = null
    pub fn Outer(self) { }
}

fn <T> text(const x: T) -> string {
    return f"{x}"
}

fn main() -> i32 {
    var i = Outer::Inner()
    var p = Outer::Pair<i32>()
    println(f"inner {i}|{text(i)}")
    println(f"pair {p}|{text(p)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      inner [[I:.* @ 0x[0-9a-f]+]]|[[I]]
// CHECK-NEXT: pair [[P:.* @ 0x[0-9a-f]+]]|[[P]]
