// A Kairo overload set named where a fn type is wanted calls the member the
// type picks, in each value position: a declared variable, an assignment, a
// `return`, an argument, a type alias, a generic parameter, a static member,
// and a generic member that only the generic one of the set matches.

fn ov(a: i32, b: i32) -> i32 { return a + b }
fn ov(a: f64, b: f64) -> f64 { return a * b }
fn mix(a: i32, b: i32) -> i32 { return a - b }
fn <T> mix(a: T, b: T) -> T { return b }

class Sq {
    static fn u2(a: i32, b: i32) -> i32 { return a * b }
    static fn u2(a: f64) -> f64 { return a }
}

type Bin = fn(i32, i32) -> i32

fn take(f: fn(i32, i32) -> i32) -> i32 { return f(5, 2) }
fn <T> apply(f: fn(T, T) -> T, x: T) -> T { return f(x, x) }
fn ret() -> fn(f64, f64) -> f64 { return ov }

fn main() -> i32 {
    var o: fn(i32, i32) -> i32 = ov
    var a: Bin                 = Sq::u2
    var m: fn(i32, i32) -> i32 = mix
    var g: fn(i64, i64) -> i64 = mix
    var r                      = ret()
    if o(3, 4) != 7 { return 1 }
    if a(3, 4) != 12 { return 2 }
    if take(ov) != 7 || take(Sq::u2) != 10 { return 3 }
    if apply(ov, 6) != 12 || apply(ov, 1.5) != 2.25 { return 4 }
    if r(2.0, 3.5) != 7.0 { return 5 }
    if m(9, 4) != 5 || g(9, 4) != 4 { return 6 }
    o = Sq::u2
    if o(3, 5) != 15 { return 7 }
    return 42
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 42
