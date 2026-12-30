// An operator that meets a requirement updates an atomic in place when the
// requirement cannot panic, beside one in the same interface that can.

import std::io::println

struct Bad { var c: i64 = 0 }

interface Steps {
    fn op + (const self, o: Self) panic(Bad) -> Self
    fn op - (const self, o: Self) -> Self
}

enum E { A, B, C }

extend E impl Steps {
    fn op + (const self, o: E) -> E {
        return E::C
    }

    fn op - (const self, o: E) -> E {
        return if (self == E::C) => E::B else => E::A
    }
}

fn main() -> i32 {
    var n:     atomic E = E::C
    var plain: E        = E::A
    n -= E::A
    println(f"{n == E::B}")
    n -= E::A
    println(f"{n == E::A}")
    plain += E::B
    n = plain
    println(f"{n == E::C}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: true
// CHECK-NEXT: true
// CHECK-NEXT: true
