// The elements of an array of atomics: a repeated value fills them, a
// constant or a generic count alike, an index reads or updates one, and a
// `for` binder holds the value it read or, as `*x`, the element.

import std::io::println

fn <eval N: usize> filled(x: i64) -> i64 {
    var a: [atomic i64; N] = [x; N]
    a[1] += 10
    var sum: i64 = 0
    for x in 0..N {
        sum += a[x]
    }

    return sum
}

fn main() -> i32 {
    var a:   [atomic i64; 4] = [1, 2, 3, 4]
    var sum: i64             = 0
    for x in a {
        sum += x
    }

    for *x in a {
        *x += 1
    }

    println(f"{sum} {a[0]} {a[3]} {filled<3>(5)}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 10 2 5 25
//
// RUN: %kairo %s --print-ir-no-deps | %FileCheck %s --check-prefix=CXX
// CXX-DAG: __kairo_atomic_load
// CXX-DAG: __kairo_atomic_store
// CXX-DAG: __kairo_atomic_fetch_add
