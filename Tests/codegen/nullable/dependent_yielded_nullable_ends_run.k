// A generic generator that yields a checked nullable of its own hands over the
// value in it as a generator of the concrete type does: objects end as often as
// there, and once where a move empties its source.

import std::io::println

static ends: i32 = 0

class Own {
    pub var id: i32
    fn Own(self, id: i32) {
        self.id = id
    }

    @move fn Own(self, other: Self) = default
    fn op finally(self) {
        ends += 1
    }
}

class Emptied {
    pub var id: i32
    fn Emptied(self, id: i32) {
        self.id = id
    }

    @move fn Emptied(self, other: Self) {
        self.id  = other.id
        other.id = 0
    }

    fn op finally(self) {
        if self.id != 0 {
            ends += 1
        }
    }
}

fn last_own(@inout xs: [Own]) -> yield Own {
    var x? = xs.pop()
    if x? {
        yield x
    }
}

fn <T> last(@inout xs: [T]) -> yield T {
    var x? = xs.pop()
    if x? {
        yield x
    }
}

fn main() -> i32 {
    var xs: [Own] = []
    xs.push(Own(1))
    xs.push(Own(2))
    ends = 0
    for x in last_own(&xs) {
        println(f"own {x.id}")
    }

    var plain = ends
    ends = 0
    for x in last(&xs) {
        println(f"own {x.id}")
    }

    println(f"as often: {ends == plain}")
    var ys: [Emptied] = []
    ys.push(Emptied(3))
    ys.push(Emptied(4))
    ends = 0
    for y in last(&ys) {
        println(f"emptied {y.id}")
    }

    println(f"ended {ends}, left {ys.size()}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe && %t.exe | %FileCheck %s
// CHECK:      own 2
// CHECK-NEXT: own 1
// CHECK-NEXT: as often: true
// CHECK-NEXT: emptied 4
// CHECK-NEXT: ended 1, left 1
