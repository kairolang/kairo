// [Z; N] with Z zero-sized holds no byte, has its N elements at one
// address, iterates N times, is viewed by a slice of length N, and
// constructs its elements in order and destroys each one. A field of that
// type takes no byte; in a generic record, [T; N] takes none where T is
// zero-sized. An index past the end still fails (arrays_oob below).

import std::io

var built: i32 = 0
var freed: i32 = 0

class Guard {
    fn Guard(self) { built += 1 }
    @copy fn Guard(self, const other: Self) { built += 1 }
    fn op finally(self) { freed += 1 }
}

struct Marker {}
struct Hold { var m: [Marker; 4]; var x: u8 }
struct <T> W { var a: [T; 3]; var n: u8 }

fn count(const a: [Marker; 4]) -> usize { return a.size() }
fn view(s: [Marker;]) -> usize { return s.size() }

fn main() -> i32 {
    var a: [Marker; 4] = [Marker {}, Marker {}, Marker {}, Marker {}]
    if sizeof [Marker; 4] != 0 || sizeof [[Marker; 3]; 4] != 0 { return 1 }
    if sizeof Hold != 1 || sizeof W<Marker> != 1 || sizeof W<u32> != 16 { return 2 }
    if &a[0] != &a[3] { return 3 }
    var n: usize = 0
    for x in a { n += 1 }
    if n != 4 || a.size() != 4 || count(a) != 4 || view(a) != 4 { return 4 }

    var h = Hold { m: [Marker {}, Marker {}, Marker {}, Marker {}], x: 9 }
    if h.x != 9 || h.m.size() != 4 { return 5 }
    var w = W<u32> { a: [1, 2, 3], n: 6 }
    if w.a[2] != 3 { return 6 }

    {
        var g: [Guard; 3]
        if built != 3 || freed != 0 { return 7 }
    }
    if built != 3 || freed != 3 { return 8 }

    var i: usize = 7
    io::print(f"{h.m[i]}")
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: { %t.exe 2>&1 || true; } | %FileCheck %s
// CHECK: index 7 is out of bounds for length 4
