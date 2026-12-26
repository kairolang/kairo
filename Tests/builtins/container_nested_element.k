// A list, a slice and a map build where the element is a pointer to a class
// declared later, or a type nested in a class, in a program that never asks for
// their text.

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
}

fn main() -> i32 {
    var h = Holder()
    var o = Outer()
    var l = Later()
    h.list.push(&l)
    h.parts.push(Outer::Inner())
    var n = h.count(h.list[..])
    println(f"{n} {o.parts.size()} {o.pairs.size()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 3 0 0
