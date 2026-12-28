// An instance of a generic struct prints its fields wherever a hole shows it: by
// itself, in a generic body, as a container's element and as another struct's
// field. A specialization prints its own fields.

import std::io::println

struct <T> Pair {
    var a: T
    var b: i32 = 7
}

struct <> Pair<bool> { var only: bool }

struct <T> Outer {
    var p: Pair<T>
    var n: T?
}

struct Fixed { var p: Pair<string> }

fn <T> show(const x: T) -> string {
    return f"{x}"
}

fn main() -> i32 {
    println(f"{Pair<i32> { a: 1 }}|{show(Pair<i32> { a: 1 })}")
    println(f"{Pair<bool> { only: true }}|{show(Pair<bool> { only: true })}")
    println(
        f"{Outer<i32> { p: Pair<i32> { a: 2 }, n: 3 }}|{show(Outer<i32> { p: Pair<i32> { a: 2 }, n: null })}",
    )

    println(f"{Fixed { p: Pair<string> { a: "x" } }}")
    var l: [Pair<i32>] = [Pair<i32> { a: 1 }, Pair<i32> { a: 2, b: 3 }]
    println(f"{l}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --match-full-lines --input-file=%t.out
// CHECK:      Pair { a: 1, b: 7 }|Pair { a: 1, b: 7 }
// CHECK-NEXT: Pair { only: true }|Pair { only: true }
// CHECK-NEXT: Outer { p: Pair { a: 2, b: 7 }, n: 3 }|Outer { p: Pair { a: 2, b: 7 }, n: null }
// CHECK-NEXT: Fixed { p: Pair { a: "x", b: 7 } }
// CHECK-NEXT: [Pair { a: 1, b: 7 }, Pair { a: 2, b: 3 }]
