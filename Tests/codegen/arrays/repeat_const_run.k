// `[x; N]` with a constant count is a list of N elements, each built from
// `x` anew, in index order: for a fixed array (local, global, argument,
// nested, a field's default), a slice and a vector. A move-only element is
// built in place.

import std::io

var calls: i32 = 0

fn next() -> i32 {
    calls += 1
    return calls
}

class Conn {
    var id: i32
    fn Conn(self, id: i32) {
        self.id = id
    }

    @copy fn Conn(self, other: Self) = delete
}

fn conn() -> Conn {
    return Conn(next())
}

struct Row {
    var bytes: [u8; 4]  = [7; 4]
    var ids:   [i32; 3] = [next(); 3]
}

const ONES = [1i32; 5]
eval TWOS = [2i64; 3]
static threes = [3u16; 6]

fn sum(const s: [i32;]) -> i32 {
    var t = 0
    for x in s {
        t += x
    }

    return t
}

fn main() -> i32 {
    var z = [0u8; 64]
    var a = [next(); 3]
    io::println(f"z {z.size()} {z[0]} {z[63]} a {a[0]} {a[1]} {a[2]}")

    var c = [conn(); 2]
    io::println(f"conn {c[0].id} {c[1].id}")

    var d: [i32; 4] = [9; 4]
    var g = [[5; 2]; 3]
    io::println(f"declared {d[3]} nested {g.size()} {g[2].size()} {g[2][1]}")

    var v: [i32] = [next(); 2]
    var s: [i32;] = [4; 3]
    io::println(f"vector {v.size()} {v[0]} {v[1]} slice {sum(s)} arg {sum([2; 4])}")

    var r = Row()
    io::println(f"row {r.bytes[3]} {r.ids[0]} {r.ids[1]} {r.ids[2]}")
    io::println(f"globals {ONES[4]} {TWOS[2]} {threes[5]} calls {calls}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      z 64 0 0 a 1 2 3
// CHECK-NEXT: conn 4 5
// CHECK-NEXT: declared 9 nested 3 2 5
// CHECK-NEXT: vector 2 6 7 slice 12 arg 8
// CHECK-NEXT: row 7 8 9 10
// CHECK-NEXT: globals 1 2 3 calls 10
