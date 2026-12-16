// Generic closures (closures.mdx, Generic Closures) called through their
// local: each call deduces the closure's own type parameters from its
// arguments, or takes the ones written (`identity<i64>(5)`), and runs that
// instance. A string goes in and comes back out; a closure with two
// parameters calls a generic function from its body at the closure's
// arguments; one captures by copy and one by pointer.

import std::io::println

fn <T> keep(x: T) -> T {
    return x
}

fn main() -> i32 {
    var identity = fn <T>(x: T) -> T { return x }
    println(f"i32: {identity(40)}")
    println(f"bool: {identity(true)}")
    var s = identity("hello")
    println(f"string: {s}")
    var wide = identity<i64>(5)
    println(f"i64: {wide}")

    const second = fn <A, B>(a: A, b: B) -> B { return keep(b) }
    println(f"second: {second(true, 9)}")

    var base = 7
    var plus = fn <T>(x: T)|base| -> i32 { return base }
    println(f"copy: {plus(false)} {plus(1)}")

    var calls = 0
    var count = fn <T>(x: T)|*calls| -> T {
        *calls += 1
        return x
    }

    var c = count(3) + count(4)
    println(f"pointer: {c} {calls}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines < %t.out
// OUT: i32: 40
// OUT-NEXT: bool: true
// OUT-NEXT: string: hello
// OUT-NEXT: i64: 5
// OUT-NEXT: second: 9
// OUT-NEXT: copy: 7 7
// OUT-NEXT: pointer: 7 2
