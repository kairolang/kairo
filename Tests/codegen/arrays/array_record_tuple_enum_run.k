// A fixed array in a tuple, a generic enum's payload and a nullable: each
// is built from a list literal and read back, the payload through a match
// binding, the nullable both as `[T; N]?` and as a generic `T?`.

import std::io

enum <T> Slot {
    Full { v: T },
    Empty,
}

fn <T> wrap(const x: T) -> usize {
    var n: T? = null
    return if n? => 0 else => 1
}

fn pick(b: bool) -> [i32; 3]? {
    if b { return [1, 2, 3] }
    return null
}

fn main() -> i32 {
    var t: ([i32; 2], i32) = ([5, 6], 7)
    t.0[0] = 4
    io::println(f"tuple {t.0[0]} {t.0[1]} {t.1}")
    var e = Slot<[i32; 2]>::Full { v: [8, 9] }
    match e {
        case .Full(const v) {
            io::println(f"enum {v[0]} {v[1]}")
        } case .Empty {
            io::println("enum empty")
        }
    }
    var a? = pick(true)
    if a? { io::println(f"nullable {a[1]} {a.size()}") }
    var z? = pick(false)
    io::println(f"null {z?} {wrap(t.0)}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      tuple 4 6 7
// CHECK-NEXT: enum 8 9
// CHECK-NEXT: nullable 2 3
// CHECK-NEXT: null false 1
