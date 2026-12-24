// A `const self` method called on what a write to a lane or a bit-field yields
// reads a copy of the written value, as one called on the lane itself does: a
// lane has no address. On a variable the write yields the variable, and a method
// that writes `self` changes it.

import std::io::println

type I4 = __builtin_i32x4

struct Narrow {
    @fieldwidth(8) var f: i32
}

extend i32 {
    fn seen(const self) -> i32 {
        return self
    }

    fn bump(self) {
        self += 100
    }
}

fn val(x: i32) -> i32 {
    return x
}

fn main() -> i32 {
    var v: I4 = [1, 2, 3, 4]

    // CHECK: stores 9 15 16 17
    println(
        f"stores {(v[1] = 9).seen()} {(v[1] |= 6).seen()} {(v[1] += 1).seen()} {(++v[1]).seen()}",
    )

    // CHECK-NEXT: ordered 7 1 17 7
    println(f"ordered {(v[2] = val(7)).seen()} {v[0]} {v[1]} {v[2]}")

    // CHECK-NEXT: chained 8 8
    println(f"chained {((v[3] = 5) += 3).seen()} {v[3]}")

    // CHECK-NEXT: prefix 3 4
    println(f"prefix {unsafe (v[0] = 3).seen()} {(unsafe v[0] += 1).seen()}")

    var s = Narrow { f: 1 }

    // CHECK-NEXT: field 9 12 13
    println(
        f"field {(s.f = 9).seen()} {(s.f = val(12)).seen()} {(++s.f).seen()}",
    )

    var x = 1
    (x = 9).bump()

    // CHECK-NEXT: variable 109
    println(f"variable {x}")

    // a postfix step yields the old value: a method changes a temporary
    (x++).bump()
    (v[1]++).bump()
    (s.f++).bump()

    // CHECK-NEXT: postfix 110 18 14
    println(f"postfix {x} {v[1]} {s.f}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.O0.exe %t.O2.exe
// RUN: %kairo %s -O0 -o %t.O0.exe 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: %t.O0.exe | %FileCheck %s
// RUN: %kairo %s -O2 -o %t.O2.exe
// RUN: %t.O2.exe | %FileCheck %s
// QUIET-NOT: warning
