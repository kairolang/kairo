// A '[x; N]' in an enum's payload builds each element from its own 'x', where
// the array is. Written out of declaration order it still runs as written when
// the values that have an order against it are declared in that order, or are
// written ahead of it. An 'x' that is the same value wherever it runs has no
// order to keep.

import std::io::println

var steps: i32 = 0

fn step() -> i32 {
    steps += 1
    return steps
}

enum Pay {
    Mid { m: i32, a: [i32; 3], k: i32 },
    None
}

fn show(const what: string, const p: Pay) {
    match p {
        case .Mid(const m, const a, const k) {
            println(f"{what}: m {m} a {a[0]} {a[1]} {a[2]} k {k}")
        }
        default { }
    }

    steps = 0
}

fn main() -> i32 {
    show("constant ahead", Pay::Mid { a: [step(); 3], k: step(), m: 9 })
    show("bound ahead", Pay::Mid { k: step(), m: step(), a: [step(); 3] })
    show("same value", Pay::Mid { a: [7; 3], k: step(), m: step() })
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: constant ahead: m 9 a 1 2 3 k 4
// CHECK: bound ahead: m 2 a 3 4 5 k 1
// CHECK: same value: m 2 a 7 7 7 k 1
