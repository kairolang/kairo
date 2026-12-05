// An overload set named where a fn type is wanted is the one member whose
// type converts to it ([over.over]): a declared variable, an assignment, a
// `return`, an argument, a type alias, a generic parameter whose T the other
// arguments deduce, a static member named through its class, and a C++ set
// at a raw fn pointer parameter. A non-generic member beats a generic one
// that also matches. No member, or two generic ones, is no value.

ffi "c++" import "overload_set_target_pick.hh"

fn ov(a: i32, b: i32) -> i32 { return a }
fn ov(a: f64, b: f64) -> f64 { return b }
fn mix(a: i32, b: i32) -> i32 { return a + b }
fn <T> mix(a: T, b: T) -> T { return b }
fn <T> amb(a: T, b: i32) -> T { return a }
fn <T> amb(a: i32, b: T) -> T { return b }

class Sq {
    static fn u2(a: i32, b: i32) -> i32 { return a }
    static fn u2(a: f64) -> f64 { return a }
}

type Bin = fn(i32, i32) -> i32

fn take(f: fn(i32, i32) -> i32) -> i32 { return f(1, 2) }
fn <T> apply(f: fn(T, T) -> T, x: T) -> T { return f(x, x) }

fn ret() -> fn(f64, f64) -> f64 { return ov }

fn accepted() -> i32 {
    var o: fn(i32, i32) -> i32 = ov
    var a: Bin                 = ov
    var s: fn(f64) -> f64      = Sq::u2
    var m: fn(i32, i32) -> i32 = mix
    var g: fn(i64, i64) -> i64 = mix
    o = Sq::u2
    return o(1, 2) + a(1, 2) + take(ov) + take(Sq::u2) + apply(ov, 3) + m(1, 2) + capply(cpick)
}

fn refused() -> i32 {
    var n: fn(bool) -> bool    = ov
    var b: fn(i32, i32) -> i32 = amb
    var t = take(amb)
    return 0
}

fn main() -> i32 { return accepted() + (ret()(1.0, 2.0) as i32) }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: overload_set_target_pick.k:40:34: error [SC094E]: 'ov' names an overloaded function, not a value; call it
// CHECK: overload_set_target_pick.k:41:34: error [SC094E]: 'amb' names an overloaded function, not a value; call it
// CHECK: overload_set_target_pick.k:42:18: error [SC094E]: 'amb' names an overloaded function, not a value; call it
