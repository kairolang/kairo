// A `finally` block runs after `return b` moved the local out. A method it
// calls there may store a new resource in the moved-from object, which the
// local's destructor then releases, in a function that may panic too.

import std::io::println

struct Refused { var code: i32 }

class Bag {
    pub var held: i32

    fn Bag(self) { self.held = 0 }

    @move fn Bag(self, other: Self) {
        self.held = other.held
        other.held = 0
    }

    fn fill(self, n: i32) {
        self.held = n
        println(f"fill {n}")
    }

    fn held_now(const self) -> i32 = self.held

    fn op finally(self) {
        if self.held != 0 {
            println(f"release {self.held}")
        }
    }
}

fn eat(b: Bag) { }

fn may_panic(k: i32) panic(Refused) -> Bag {
    if k < 0 {
        panic Refused { code: 1 }
    }

    var b = Bag()
    b.fill(1)
    finally { b.fill(2) }
    return b
}

// Moved by a call on another path, so its moves clear a flag.
fn plain(k: i32) -> Bag {
    var b = Bag()
    b.fill(3)
    if k < 0 {
        eat(b)
        return Bag()
    }

    finally { b.fill(4) }
    return b
}

// A `finally` that only reads the moved-from object leaves nothing in it.
fn reads(k: i32) panic(Refused) -> Bag {
    if k < 0 {
        panic Refused { code: 1 }
    }

    var b = Bag()
    b.fill(5)
    finally { println(f"left {b.held_now()}") }
    return b
}

fn main() -> i32 {
    try {
        var a = may_panic(5)
        println(f"a {a.held}")
    } catch {
        return 1
    }

    if true {
        var c = plain(5)
        println(f"c {c.held}")
    }

    try {
        var d = reads(5)
        println(f"d {d.held}")
    } catch {
        return 1
    }

    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK:      fill 1
// CHECK-NEXT: fill 2
// CHECK-NEXT: release 2
// CHECK-NEXT: a 1
// CHECK-NEXT: release 1
// CHECK-NEXT: fill 3
// CHECK-NEXT: fill 4
// CHECK-NEXT: release 4
// CHECK-NEXT: c 3
// CHECK-NEXT: release 3
// CHECK-NEXT: fill 5
// CHECK-NEXT: left 0
// CHECK-NEXT: d 5
// CHECK-NEXT: release 5
// CHECK-NOT:  {{.}}
