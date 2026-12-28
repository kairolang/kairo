// A value is handed on beside the flag of the local that held it, and no
// 'operator,' of C++ sees the two: every form builds beside a header that forbids
// one there, for a C++ class, a Kairo class and a library type

ffi "c++" import "inputs/none.hh"

import std::io::println

class Owner {
    pub var id: i32

    pub fn Owner(self, id: i32) {
        self.id = id
    }

    @move fn Owner(self, other: Self) {
        self.id  = other.id
        other.id = 0
    }

    fn op finally(self) {
        if self.id != 0 {
            println(f"end {self.id}")
        }
    }
}

class Pair {
    pub var a: Owner
    pub var b: Point

    pub fn Pair(self, a: Owner, b: Point) {
        self.a = a
        self.b = b
    }
}

fn <T impl Copyable> same(const x: T) -> T {
    return x
}

fn word(n: i32) -> string {
    return f"w{n}"
}

fn maybe(c: bool) -> Point? {
    if c {
        return make_point(8)
    }

    return null
}

fn risky(c: bool) panic -> Owner {
    if c {
        panic "no"
    }

    return Owner(7)
}

fn eat(o: Owner) -> i32 {
    return o.id
}

fn give(c: bool, o: Owner) -> Owner {
    if c {
        return o
    }

    return Owner(2)
}

fn main() -> i32 {
    println(f"coalesce {(maybe(false) ?? make_point(9)).value()}")
    println(f"generic {same(make_point(5)).value()}")
    println(f"text {word(1) + word(2)}")

    var got = try risky(true) catch => Owner(1)
    println(f"try {got.id}")
    got = Owner(3)
    println(f"assigned {got.id}")

    // moved on one path: the flag is cleared beside the moved value
    var on = Owner(4)
    if maybe(true) != null {
        println(f"moved {eat(on)}")
    }

    var kept = give(true, Owner(5))
    var own  = Owner(6)
    var by   = fn () -> i32 { return own.id }
    println(f"capture {kept.id} {by()}")

    var pair = Pair(Owner(8), make_point(9))
    var tup  = (Owner(10), "x", make_point(11))
    println(
        f"parts {pair.a.id} {pair.b.value()} {tup.0.id} {tup.1} {tup.2.value()}",
    )

    var names: {string: Point}
    names["a"] = make_point(12)
    println(f"map {names["a"].value()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s
// CHECK:      coalesce 9
// CHECK-NEXT: generic 5
// CHECK-NEXT: text w1w2
// CHECK-NEXT: try 1
// CHECK-NEXT: end 1
// CHECK-NEXT: assigned 3
// CHECK-NEXT: end 4
// CHECK-NEXT: moved 4
// CHECK-NEXT: capture 5 6
// CHECK-NEXT: parts 8 9 10 x 11
// CHECK-NEXT: map 12
// CHECK-NEXT: end 10
// CHECK-NEXT: end 8
// CHECK-NEXT: end 6
// CHECK-NEXT: end 5
// CHECK-NEXT: end 3
