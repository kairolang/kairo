// A specialization passes a `const` parameter as its primary does, whatever
// the argument: a number, a pointer, a `fn` value, a nullable, an enum.

import std::io

enum E { A = 4, B = 5 }

fn <U> f(const x: U) -> i32 { return 0 }
fn <> f<i32>(const x: i32) -> i32 { return x }
fn <> f<*i32>(const x: *i32) -> i32 { return *x + 1 }
fn <> f<fn () -> i32>(const x: fn () -> i32) -> i32 { return x() }
fn <> f<E>(const x: E) -> i32 { return x as i32 }
fn <> f<string>(const x: string) -> i32 { return x.size() as i32 }

fn <U> g(const x: U?, y: i32) -> i32 { return 0 }
fn <> g<i32>(const x: i32?, y: i32) -> i32 { return (x ?? 1) + y }

fn <U, V> h(const x: U, const y: V) -> i32 { return 0 }
fn <> h<i32, bool>(const x: i32, const y: bool) -> i32 { return if y => x else => -x }

fn nine() -> i32 = 9

fn <U> through(const x: U) -> i32 { return f(x) }

fn main() -> i32 {
    var a: i32          = 5
    var n: i32?         = 6
    var k: fn () -> i32 = nine
    std::println(f"{f(a)} {f<i32>(7)} {f(2u8)} {f(&a)} {f(k)} {f(E::B)} {f("abc")}")
    std::println(f"{g(n, 10)} {h(a, false)} {h(a, a)} {through(8)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 5 7 0 6 9 5 3
// CHECK-NEXT: 16 -5 0 8
