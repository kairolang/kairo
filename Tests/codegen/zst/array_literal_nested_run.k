// An array literal of zero-sized arrays, built as a local and passed to a
// parameter: each inner literal is the inner array itself, so the outer
// array's constructor takes one argument per element.
import std::io

struct Marker {}

fn rows(const a: [[Marker; 2]; 3]) -> usize {
    return a.size() * 10 + a[0].size()
}

fn <eval N: usize> generic(const a: [[Marker; 2]; N]) -> usize {
    return a.size() * 10 + a[0].size()
}

fn main() -> i32 {
    const local: [[Marker; 2]; 2] = [[Marker {}, Marker {}], [Marker {}, Marker {}]]
    if local.size() != 2 || local[1].size() != 2 { return 1 }
    if rows([[Marker {}, Marker {}], [Marker {}, Marker {}], [Marker {}, Marker {}]]) != 32 { return 2 }
    if generic([[Marker {}, Marker {}], [Marker {}, Marker {}]]) != 22 { return 3 }
    io::print("ok")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 -o %t.exe
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: ok
