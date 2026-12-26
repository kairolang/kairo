// An eval function with an atomic local runs at compile time: there is one
// thread, and each operation is the plain one.

import std::io::println

eval fn sum(n: i32) -> i64 {
    var total: atomic i64 = 0
    for var i = 1; i <= n; ++i {
        total += i
    }

    total -= 5
    total |= 1
    return total
}

eval fn flags() -> bool {
    var b: atomic bool = false
    b = true
    return b
}

eval TOTAL = sum(10)
eval SET   = flags()

fn main() -> i32 {
    var a: [i32; sum(3) as usize]
    println(f"{TOTAL} {SET} {a.size()} {sum(10)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// OUT: 51 true 1 51
// RUN: %kairo %s --print-ir-no-deps --cache-dir %t.d | %FileCheck %s --check-prefix=CXX \
// RUN:   -DI64=%if host-darwin || host-windows %{"signed long long"%} %else %{"signed long"%}
// CXX: ::__kairo_atomic<[[I64]]> total
