// A generic function named without its generic arguments, where a fn type
// deduces them, is that instance: each value below calls it. The positions
// are a declared variable, an assignment, a `return`, an argument, a type
// alias of a concrete and of a generic fn type, a generic `f: fn(T, T) -> T`
// whose T the other arguments deduce, and a static generic named through
// its class.

import std::io::println

fn <T> second(a: T, b: T) -> T { return b }

class Sq {
    static fn <T> pick(a: T, b: T) -> T { return a }
}

type Bin = fn(i32, i32) -> i32
type <T> GBin = fn(T, T) -> T

fn take(f: fn(i32, i32) -> i32) -> i32 { return f(1, 2) }
fn ret() -> fn(i32, i32) -> i32 { return second }
fn ret_alias() -> Bin { return second }
fn <T> apply(f: fn(T, T) -> T, x: T, y: T) -> T { return f(x, y) }
fn <T> apply_alias(f: GBin<T>, x: T, y: T) -> T { return f(x, y) }

fn main() -> i32 {
    var h: fn(i32, i32) -> i32 = second
    var a: Bin                 = second
    var g: GBin<i64>           = second
    var s: fn(i32, i32) -> i32 = Sq::pick
    var r                      = ret()
    var ra                     = ret_alias()
    var big: i64               = 40
    println(f"var {h(3, 4)} alias {a(5, 6)} galias {g(7, 8)} static {s(20, 21)}")
    println(f"ret {r(9, 10)} ret_alias {ra(11, 12)} arg {take(second)}")
    println(f"apply {apply(second, 13, 14)} apply_alias {apply_alias(second, 15, 16)} apply_i64 {apply(second, big, big + 1)}")
    h = second
    println(f"assigned {h(30, 31)}")
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error [
// DIAG-NOT: I011W
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: var 4 alias 6 galias 8 static 20
// CHECK-NEXT: ret 10 ret_alias 12 arg 2
// CHECK-NEXT: apply 14 apply_alias 16 apply_i64 41
// CHECK-NEXT: assigned 31
