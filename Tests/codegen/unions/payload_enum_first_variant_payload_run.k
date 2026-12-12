// A union's first field is an enum whose first variant carries a payload:
// zero bytes are not a value to build it from, so the union's default
// goes on the integer after it.

import std::io::println

enum Op {
    Add { a: i32 },
    Nop,
}

union Cell {
    var code: Op
    var n: i64
}

fn operand(o: Op) -> i32 {
    return match o {
        case .Add(const a) => a
        case .Nop => -1
    }
}

fn main() -> i32 {
    var z: Cell
    println(f"zero {z.n}")

    var c = Cell { code: .Add { a: 7 } }
    println(f"add {operand(c.code)}")

    c.n = 42
    println(f"n {c.n}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: zero 0
// CHECK-NEXT: add 7
// CHECK-NEXT: n 42
