// The last statement of a `({ ... })` is its value, whatever it does to an
// atomic: an update gives what it leaves, `n--` what was there, and a bare
// name is read. Written on their own, or as the arm of an `if`, a `match` or
// a `catch`.

import std::io::println

struct Bad {
    var c: i64 = 0
}

@no_inline
fn show(x: i32) -> i32 {
    return x
}

@no_inline
fn give(v: i64) panic(Bad) -> i64 {
    if v < 0 {
        panic Bad()
    }

    return v
}

fn main() -> i32 {
    var n: atomic i64 = 10
    var a             = ({ show(1); n += 5 })
    var b             = ({ show(2); ++n })
    var c             = ({ show(3); n })
    var d             = ({ show(4); n-- })
    println(f"{a} {b} {c} {d} {n}")

    var e = ({ show(5); n += try give(4) catch => 0 })
    var g = ({ show(6); n *= 2 })
    println(f"{e} {g} {n}")

    var h = if (show(1) == 1) => ({ show(7); n += 1 }) else => 0
    var i = match show(2) {
        case 2 => ({ show(8); n += 1 })
        default => 0
    }

    var j = try give(-1) catch => ({ show(9); n += 1 })
    println(f"{h} {i} {j} {n}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 15 16 16 16 15
// CHECK-NEXT: 19 38 38
// CHECK-NEXT: 39 40 41 41
//
// Each of these updates is one operation.
// RUN: rm -rf %t.ir
// RUN: %kairo %s --emit=llvm-ir -O1 --cache-dir %t.ir
// RUN: %FileCheck %s --check-prefix=IR < %t.ir/tail_values.ll
// IR: atomicrmw add {{.*}} seq_cst
