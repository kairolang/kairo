// A loop over a proven nullable borrows the value in place: the value is
// neither copied nor ended by the loop, however the loop is left, and can be
// moved out of the nullable afterwards. Every `R` ends once

import std::io::println

class R {
    pub var id: i32 = 0

    pub fn R(self, id: i32) {
        self.id = id
    }

    @move fn R(self, other: Self) {
        self.id  = other.id
        other.id = 0
    }

    fn op finally(self) {
        if self.id != 0 {
            println(f"end {self.id}")
        }
    }
}

fn some(base: i32) -> [R]? {
    var v: [R] = []
    v.push(R(base + 1))
    v.push(R(base + 2))
    return v
}

fn whole() {
    var t? = some(10)
    if !t? {
        return
    }

    for *r in t {
        println(f"see {r->id}")
    }

    var taken = unwrap!(t)
    println(f"taken {taken.size()}")
}

fn broken() {
    var t? = some(20)
    if t? {
        for *r in t {
            println(f"see {r->id}")
            break
        }
    }

    println("broke")
}

fn returned() -> i32 {
    var t? = some(30)
    if t? {
        for *r in t {
            return r->id
        }
    }

    return 0
}

fn searched() {
    var s: string? = "abc".copy()
    if s? {
        for c in s {
            println(f"{c}")
        }

        println(f"{'c' in s}")
        var taken = unwrap!(s)
        println(taken)
    }
}

fn main() -> i32 {
    whole()
    println("--")
    broken()
    println("--")
    println(f"got {returned()}")
    println("--")
    searched()
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: see 11
// CHECK-NEXT: see 12
// CHECK-NEXT: taken 2
// CHECK-NEXT: end 12
// CHECK-NEXT: end 11
// CHECK-NEXT: --
// CHECK-NEXT: see 21
// CHECK-NEXT: broke
// CHECK-NEXT: end 22
// CHECK-NEXT: end 21
// CHECK-NEXT: --
// CHECK-NEXT: end 32
// CHECK-NEXT: end 31
// CHECK-NEXT: got 31
// CHECK-NEXT: --
// CHECK-NEXT: a
// CHECK-NEXT: b
// CHECK-NEXT: c
// CHECK-NEXT: true
// CHECK-NEXT: abc
// CHECK-NOT: {{.}}
