// A `for` over a generator call whose argument holds a `for` over a
// generator of its own, in a closure or in a statement expression: each loop
// runs its own body, once per element.

import std::io::println

fn upto(n: i32) -> yield i32 {
    for i in 0..n {
        yield i
    }
}

@no_inline
fn call(f: fn() -> i32) -> i32 { return f() }

fn in_closure() -> i32 {
    var total = 0
    for x in upto(call(fn () -> i32 {
        var s = 0
        for y in upto(3) {
            s += y
        }

        return s
    })) {
        total += x + 1
    }

    return total
}

fn in_stmt_expr(k: i32) -> i32 {
    var total = 0
    for x in upto(({
        var s = 0
        for y in upto(k) {
            s += y
        }

        s
    })) {
        total += x + 1
    }

    return total
}

fn main() -> i32 {
    println(f"closure {in_closure()}")
    println(f"block {in_stmt_expr(3)} {in_stmt_expr(4)}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: closure 6
// CHECK-NEXT: block 6 21
