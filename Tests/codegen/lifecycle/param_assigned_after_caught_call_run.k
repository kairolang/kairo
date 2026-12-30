// A by-value parameter is a named argument written behind one that panics, and
// is assigned after the catch: the value it is given ends with the function.
// Its first value ends once too, in the call or in the assignment. The class's
// move empties what it moves from. The ends of each value are counted, so one
// that ends twice shows.

import std::io::println

var firsts:  i32 = 0
var seconds: i32 = 0

class Tag {
    pub var id: i32

    fn Tag(self, id: i32) {
        self.id = id
    }

    @move fn Tag(self, other: Self) {
        self.id  = other.id
        other.id = 0
    }

    fn op finally(self) {
        if self.id == 1 {
            firsts += 1
        } else if self.id == 2 {
            seconds += 1
        }
    }
}

fn may(x: i32) panic -> i32 {
    if x == 1 {
        panic "left"
    }

    return x
}

fn take(t: Tag, x: i32) -> i32 {
    return x
}

fn assign(a: Tag, b: Tag, x: i32) {
    try {
        var z = take(x: may(x), t: a)
        return
    } catch {
        println("caught")
    }

    a = b
    println(f"in {a.id}: {firsts} {seconds}")
}

fn main() -> i32 {
    assign(Tag(1), Tag(2), 1)
    println(f"done: {firsts} {seconds}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: caught
// CHECK-NEXT: in 2: 1 0
// CHECK-NEXT: done: 1 1
