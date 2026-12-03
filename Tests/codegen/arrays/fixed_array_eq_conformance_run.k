// A fixed array is Eq when its element is: `==` and `!=` compare element
// by element at every depth, and the array meets an `impl Eq` bound and a
// generic body's `==`. Covers arrays of arrays, an
// array of a record with its own `op ==`, a struct whose `op ==` compares
// an array field, a const array, and arrays as generic arguments.

import std::io

class P {
    pub var x: i32 = 0

    pub fn P(self, x: i32) {
        self.x = x
    }

    pub fn op ==(const self, const o: P) -> bool {
        return self.x == o.x
    }
}

struct Grid {
    var cells: [[i32; 2]; 2]

    pub fn op ==(const self, const o: Grid) -> bool {
        return self.cells == o.cells
    }
}

fn <T impl Eq> same(const a: T, const b: T) -> bool {
    return a == b
}

fn <T impl Eq> differ(const a: T, const b: T) -> bool {
    return a != b
}

const K: [[i32; 2]; 2] = [[1, 2], [3, 4]]

fn main() {
    var m: [[i32; 2]; 2] = [[1, 2], [3, 4]]
    var n: [[i32; 2]; 2] = [[1, 2], [3, 4]]
    var o: [[i32; 2]; 2] = [[1, 2], [3, 5]]
    io::println(f"nested {m == n} {m == o} {m != n} {m != o}")

    var d: [[[i32; 2]; 2]; 2] = [[[1, 2], [3, 4]], [[5, 6], [7, 8]]]
    var e: [[[i32; 2]; 2]; 2] = [[[1, 2], [3, 4]], [[5, 6], [7, 8]]]
    var f: [[[i32; 2]; 2]; 2] = [[[1, 2], [3, 4]], [[5, 6], [7, 9]]]
    io::println(f"deep {d == e} {d == f}")

    var ps: [[P; 2]; 2] = [[P(1), P(2)], [P(3), P(4)]]
    var qs: [[P; 2]; 2] = [[P(1), P(2)], [P(3), P(4)]]
    var rs: [[P; 2]; 2] = [[P(1), P(2)], [P(3), P(0)]]
    io::println(f"record {ps == qs} {ps == rs}")

    var g = Grid { cells: [[1, 2], [3, 4]] }
    var h = Grid { cells: [[1, 2], [3, 4]] }
    var i = Grid { cells: [[0, 2], [3, 4]] }
    io::println(f"field {g == h} {g == i}")

    io::println(f"const {K == m} {K == o}")

    var a: [i32; 2] = [1, 2]
    var b: [i32; 2] = [2, 1]
    io::println(
        f"generic {same(a, a)} {same(a, b)} {same(m, n)} {same(m, o)} {differ(m, o)} {same(ps, qs)}",
    )
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --match-full-lines < %t.out
// CHECK:      nested true false false true
// CHECK-NEXT: deep true false
// CHECK-NEXT: record true false
// CHECK-NEXT: field true false
// CHECK-NEXT: const true false
// CHECK-NEXT: generic true false true false true true
