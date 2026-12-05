// A generic function named without its generic arguments is a value where
// the fn type it converts to deduces them: a declared variable, an
// assignment, a `return`, an argument, through a type alias of a concrete or
// a generic fn type, and a generic parameter `f: fn(T, T) -> T` whose T the
// other arguments deduce. Where nothing fixes T (`only_f(second)`) the call
// has no viable candidate. A Kairo overload set stays no value against a fn
// type, an argument included (it reached codegen unpromoted).

fn <T> second(a: T, b: T) -> T { return b }
fn ov(a: i32, b: i32) -> i32 { return a }
fn ov(a: f64, b: f64) -> f64 { return a }

class Sq {
    static fn u2(a: i32, b: i32) -> i32 { return a }
    static fn u2(a: f64) -> f64 { return a }
    static fn <T> pick(a: T, b: T) -> T { return a }
}

type Bin = fn(i32, i32) -> i32
type <T> GBin = fn(T, T) -> T

fn take(f: fn(i32, i32) -> i32) -> i32 { return f(1, 2) }
fn <T> apply(f: fn(T, T) -> T, x: T) -> T { return f(x, x) }
fn <T> apply_alias(f: GBin<T>, x: T) -> T { return f(x, x) }
fn <T> only_f(f: fn(T, T) -> T) -> i32 { return 0 }

fn accepted() -> i32 {
    var h: fn(i32, i32) -> i32 = second
    var a: Bin                 = second
    var g: GBin<i64>           = second
    var s: fn(i32, i32) -> i32 = Sq::pick
    h = second
    return h(1, 2) + a(1, 2) + s(1, 2) + take(second) + apply(second, 3) + apply_alias(second, 4) + (g(1, 2) as i32)
}

fn ret() -> fn(i32, i32) -> i32 { return second }
fn ret_alias() -> Bin { return second }

fn refused() -> i32 {
    var w: fn(i32, f64) -> i32 = second
    var o: fn(i32, i32) -> i32 = ov
    var t = take(ov)
    var u = take(Sq::u2)
    var n = only_f(second)
    return 0
}

fn main() -> i32 { return accepted() + ret()(1, 2) + ret_alias()(1, 2) }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: generic_fn_target_deduce.k:40:34: error [SC094E]: 'second' is a generic function; it is a value only as one instance, with every generic argument written
// CHECK: generic_fn_target_deduce.k:41:34: error [SC094E]: 'ov' names an overloaded function, not a value; call it
// CHECK: generic_fn_target_deduce.k:42:18: error [SC094E]: 'ov' names an overloaded function, not a value; call it
// CHECK: generic_fn_target_deduce.k:43:18: error [SC094E]: 'Sq::u2' names an overloaded function, not a value; call it
// CHECK: generic_fn_target_deduce.k:44:13: error [SC063E]: no matching overload for call to 'only_f'
// CHECK: note [I900N]: candidate not viable: could not deduce every generic parameter from the arguments; a function named as an argument deduces none, write its generic arguments
