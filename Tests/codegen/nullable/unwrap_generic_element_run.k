// In a generic body `unwrap!(xs[i])` of a payload the instance may not copy
// reads the element where it is: a move-only instance borrows it, with no
// copy of the `T?`, and a copying instance takes a copy of the payload.

import std::io::println

class Tracked {
    pub var id: i32
    pub fn Tracked(self, id: i32) { self.id = id }
    @move fn Tracked(self, other: Self) { self.id = other.id; other.id = 0 }
}

class <T> Pair {
    pub var slots: [T?; 2]
    pub fn Pair(self, @move a: T) { self.slots = [a, null] }
}

fn <T> look(const t: T) -> i32 { return 3 }

fn <T> borrowed(p: *Pair<T>) -> i32 { return look<T>(unwrap!(p->slots[0])) }

fn <T> taken(p: *Pair<T>) -> T { return unwrap!(p->slots[0]) }

fn peek(const t: Tracked) -> i32 { return t.id }

fn main() -> i32 {
    var h = Pair<Tracked>(Tracked(41))
    println(f"borrow {borrowed<Tracked>(&h)}")
    println(f"held {peek(unwrap!(h.slots[0]))}")

    var n = Pair<i32>(7)
    var a = taken<i32>(&n)
    var b = taken<i32>(&n)
    println(f"copies {a} {b}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: borrow 3
// CHECK: held 41
// CHECK: copies 7 7
