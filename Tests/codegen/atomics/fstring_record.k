// A record printed through its fields loads each atomic one, an array of them
// element by element: the value is printed, never the place.

import std::io::println

struct Stats {
    var hits: atomic i64      = 7
    var per:  [atomic i32; 3]
    var ok:   atomic bool     = true
}

fn main() -> i32 {
    var s = Stats {}
    s.hits += 1
    s.per[1] = 20
    println(f"{s}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// OUT: Stats { hits: 8, per: [0, 20, 0], ok: true }
// RUN: %kairo %s --print-ir-no-deps --cache-dir %t.d | %FileCheck %s --check-prefix=CXX
// CXX: ::__kairo_atomic_values(this->hits).v
// CXX: ::__kairo_atomic_values(this->per).v
// CXX: ::__kairo_atomic_values(this->ok).v
