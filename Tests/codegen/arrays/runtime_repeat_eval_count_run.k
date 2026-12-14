// `[f(); n]` with a run-time count builds a runtime array: the count is
// evaluated once and `f` once per element, in index order; a move-only
// element type is built in place.

import std::io

var calls: i32 = 0
var counts: i32 = 0

@no_inline
fn count(x: usize) -> usize {
    counts += 1
    return x
}

fn next() -> i32 {
    calls += 1
    return calls * 10
}

class Conn {
    var id: i32
    fn Conn(self, id: i32) {
        self.id = id
    }

    @copy fn Conn(self, other: Self) = delete
}

fn make() -> Conn {
    calls += 1
    return Conn(calls)
}

fn main() -> i32 {
    var a = [next(); count(4)]
    io::println(f"{a.size()} {a[0]} {a[1]} {a[2]} {a[3]} calls {calls} counts {counts}")
    var b = [make(); count(3)]
    io::println(f"{b[0].id} {b[1].id} {b[2].id} calls {calls}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      4 10 20 30 40 calls 4 counts 1
// CHECK-NEXT: 5 6 7 calls 7
