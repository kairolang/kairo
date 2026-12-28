// The text of a list, a slice and a map whose element is a pointer to a class
// declared later or a type nested in a class.

import std::io::println

class Holder {
    pub var list:  [*Later?]
    pub var map:   {i32: *Later?}
    pub var parts: [Outer::Inner]
    pub fn Holder(self) { }

    pub fn count(const self, some: [const *Later?;]) -> usize {
        return self.list.size() + self.map.size() + self.parts.size() + some.size()
    }
}

class Outer {
    pub class Inner {
        pub var a: i32 = 1
        pub fn Inner(self) { }
    }

    pub class <T> Pair {
        pub var a: i32 = 1
        pub fn Pair(self) { }
    }

    pub var parts: [Self::Inner]
    pub var pairs: {i32: Self::Pair<i32>}
    pub fn Outer(self) { }
}

class Later {
    pub var a: i32 = 1
    pub fn Later(self) { }
    pub fn repr(const self) -> string = "later"
}

fn main() -> i32 {
    var h = Holder()
    var o = Outer()
    var l = Later()
    h.list.push(&l)
    h.list.push(null)
    h.map[1] = &l
    h.parts.push(Outer::Inner())
    println(f"none {o.parts} {o.pairs}")
    println(f"at {&l}")
    println(f"list {h.list}")
    println(f"slice {h.list[..]}")
    println(f"map {h.map}")
    println(f"one {h.parts[0]}")
    println(f"nested {h.parts}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      none [] {}
// CHECK-NEXT: at [[L:.* @ 0x[0-9a-f]+]]
// CHECK-NEXT: list {{\[}}[[L]], null]
// CHECK-NEXT: slice {{\[}}[[L]], null]
// CHECK-NEXT: map {1: [[L]]}
// CHECK-NEXT: one [[I:.* @ 0x[0-9a-f]+]]
// CHECK-NEXT: nested {{\[}}[[I]]]
