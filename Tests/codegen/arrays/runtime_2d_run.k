// Rows of a run-time length: `[[T; n]; m]`, and `[[T; n]; 4]` with a
// constant row count. One block of elements; a row reads as a view of its
// elements. Default-initialised, written, read, sized, iterated by row and
// by element, a row passed to a runtime-array parameter, empty rows, and
// elements with a constructor and a destructor, on both storage paths.

import std::io

var built: i64 = 0
var gone: i64 = 0

@no_inline
fn len_of(x: usize) -> usize {
    return x
}

fn row_sum(n: usize, const r: [i64; n]) -> i64 {
    var s: i64 = 0
    for v in r {
        s += v
    }

    return s
}

class Cell {
    var v: i64 = 2
    fn Cell(self) {
        built += 1
    }

    fn op finally(self) {
        gone += 1
    }
}

fn cells(n: usize, m: usize) -> i64 {
    var g: [[Cell; n]; m]
    var s: i64 = 0
    for row in g {
        for var j: usize = 0; j < row.size(); ++j {
            s += row[j].v
        }
    }

    return s
}

fn main() -> i32 {
    var n = len_of(3)
    var m = len_of(4)
    var a: [[i64; n]; m]
    io::println(f"size {a.size()} row {a[0].size()} bytes {sizeof a} first {a[2][1]}")
    for var i: usize = 0; i < a.size(); ++i {
        for var j: usize = 0; j < a[i].size(); ++j {
            a[i][j] = (i * 10 + j) as i64
        }
    }

    var t: i64 = 0
    for row in a {
        t += row_sum(n, row)
    }

    io::println(f"total {t} last {a[m - 1][n - 1]} row {row_sum(n, a[2])}")
    var b: [[i32; n]; 2]
    b[1][2] = 5
    io::println(f"fixed rows {b.size()} {b[1][2]} {b[0][2]} bytes {sizeof b}")
    var e: [[u8; len_of(0)]; m]
    var count: usize = 0
    for r in e {
        count += r.size() + 1
    }

    io::println(f"empty {e.size()} {count} bytes {sizeof e}")
    io::println(f"cells {cells(len_of(2), len_of(3))} built {built} gone {gone}")
    return 0
}

// --- lit wiring ---
// REQUIRES: host-linux
// RUN: rm -f %t.exe
// RUN: %kairo %s %S/runtime_stack_none.c -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// RUN: rm -f %t.exe
// RUN: %kairo %s %S/runtime_stack_hook.c -O2 -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      size 4 row 3 bytes 96 first 0
// CHECK-NEXT: total 192 last 32 row 63
// CHECK-NEXT: fixed rows 2 5 0 bytes 24
// CHECK-NEXT: empty 4 4 bytes 0
// CHECK-NEXT: cells 12 built 6 gone 6
