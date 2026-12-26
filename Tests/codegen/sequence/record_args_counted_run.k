// Objects made in the arguments of one call are the call's: each is made once
// and ended once, whatever calls stand after it in the list. Asked of a free
// function, a parameter named '_', a constructor, a method, and a call inside
// an argument of another.
//
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -O0 -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// RUN: rm -f %t.o2.exe
// RUN: %kairo %s -w -O2 -o %t.o2.exe
// RUN: %t.o2.exe | %FileCheck %s --match-full-lines

import std::println

static made:  i32 = 0
static ended: i32 = 0

class Guard {
    var id: i32

    fn Guard(self, id: i32) {
        self.id = id
        made += 1
    }

    fn op finally(self) {
        println(f"end {self.id}")
        ended += 1
    }
}

class Pair {
    var n: i32

    fn Pair(self, a: Guard, b: Guard) {
        println(f"pair {a.id} {b.id}")
        self.n = a.id + b.id
    }

    fn sum(const self, a: Guard, b: Guard) -> i32 {
        println(f"sum {a.id} {b.id}")
        return self.n + a.id + b.id
    }
}

fn two(a: Guard, b: Guard) -> i32 {
    println(f"two {a.id} {b.id}")
    return a.id + b.id
}

fn three(a: Guard, b: Guard, c: Guard) -> i32 {
    println(f"three {a.id} {b.id} {c.id}")
    return a.id + b.id + c.id
}

fn discards(_: Guard, b: Guard) -> i32 {
    println(f"discards {b.id}")
    return b.id
}

fn row(const what: string) {
    println(f"{what}: {made} made, {ended} ended")
    made  = 0
    ended = 0
}

fn main() -> i32 {
    two(Guard(1), Guard(2))
    row("two")
    three(Guard(1), Guard(2), Guard(3))
    row("three")
    discards(Guard(1), Guard(2))
    row("discards")
    {
        var p = Pair(Guard(1), Guard(2))
        row("constructor")
        p.sum(Guard(3), Guard(4))
        row("method")
    }

    two(Guard(two(Guard(1), Guard(2))), Guard(4))
    row("nested")
    return 0
}

// CHECK: two 1 2
// CHECK-NEXT: end 2
// CHECK-NEXT: end 1
// CHECK-NEXT: two: 2 made, 2 ended
// CHECK-NEXT: three 1 2 3
// CHECK-NEXT: end 3
// CHECK-NEXT: end 2
// CHECK-NEXT: end 1
// CHECK-NEXT: three: 3 made, 3 ended
// CHECK-NEXT: discards 2
// CHECK-NEXT: end 2
// CHECK-NEXT: end 1
// CHECK-NEXT: discards: 2 made, 2 ended
// CHECK-NEXT: pair 1 2
// CHECK-NEXT: end 2
// CHECK-NEXT: end 1
// CHECK-NEXT: constructor: 2 made, 2 ended
// CHECK-NEXT: sum 3 4
// CHECK-NEXT: end 4
// CHECK-NEXT: end 3
// CHECK-NEXT: method: 2 made, 2 ended
// CHECK-NEXT: two 1 2
// CHECK-NEXT: end 2
// CHECK-NEXT: two 3 4
// CHECK-NEXT: end 4
// CHECK-NEXT: end 3
// CHECK-NEXT: end 1
// CHECK-NEXT: nested: 4 made, 4 ended
