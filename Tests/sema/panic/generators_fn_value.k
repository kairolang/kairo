// A generator that may panic with a declared set is a `fn` value. Its type
// returns the handle that carries the set, `PanicYield<T, E...>`, and has no
// set of its own: the call makes the handle and cannot panic. The steps of a
// handle a call through the value returns may panic with the set, under the
// rules of any call that may panic. A generator whose set is inferred has no
// handle type, so it must declare its set to be a value (SC219E).

struct E1 { var code: i32 }
struct E2 {}

fn declared(n: i32) panic(E1) -> yield i32 {
    if n < 0 { panic E1 { code: n } }
    yield n
}

fn inferred(n: i32) panic -> yield i32 {
    yield n
    panic E2 {}
}

// --- accepted -------------------------------------------------------------

fn drive(f: fn(i32) -> PanicYield<i32, E1>, n: i32) panic(E1) -> i32 {
    var s: i32 = 0
    for x in f(n) { s += x }
    return s
}

fn held() -> i32 {
    var f: fn(i32) -> PanicYield<i32, E1> = declared
    var g = declared
    try {
        var h = g(2)
        var v? = h.next()
        for x in f(1) { return x }
    } catch e: E1 { return e.code }
    return try drive(declared, 3) catch e: E1 => e.code
}

fn widened() panic(E1) -> i32 {
    var w: fn(i32) panic(E1) -> PanicYield<i32, E1> = declared
    var h = w(1)
    var v? = h.next()
    return 0
}

// --- rejected -------------------------------------------------------------

fn uncaught_next(f: fn(i32) -> PanicYield<i32, E1>) -> i32 {
    var h = f(1)
    var v? = h.next()
    return 0
}

fn uncaught_loop() -> i32 {
    var f = declared
    for x in f(1) { return x }
    return 0
}

fn outside_set(f: fn(i32) -> PanicYield<i32, E1>) panic(E2) -> i32 {
    var h = f(1)
    var v? = h.next()
    return 0
}

fn wrong_type() -> i32 {
    var f: fn(i32) -> Yield<i32> = declared
    return 0
}

fn as_inferred() -> i32 {
    var f = inferred
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: generators_fn_value.k:51:14: error [SC221E]: unhandled panic: 'next' may panic with 'E1', and 'uncaught_next' is not marked 'panic'
// CHECK: generators_fn_value.k:51:14: note [SC221N]: or handle it here
// CHECK: generators_fn_value.k:57:14: error [SC221E]: unhandled panic: this 'for' loop may panic with 'E1', and 'uncaught_loop' is not marked 'panic'
// CHECK: generators_fn_value.k:57:14: note [SC221N]: or put the loop in a 'try' and handle it there
// CHECK: generators_fn_value.k:63:14: error [SC221E]: 'E1' is not in the declared panic set of 'outside_set'
// CHECK: generators_fn_value.k:68:36: error [SC028E]: cannot convert 'unsafe fn (i32) -> PanicYield<i32, E1>' to 'fn (i32) -> Yield<i32>'
// CHECK: generators_fn_value.k:73:13: error [SC219E]: 'inferred' is used as a value, but its panic set is inferred: a 'fn' value's type carries the set, so 'inferred' must declare it
// CHECK: generators_fn_value.k:16:1: note [SC219N]: 'inferred' is declared here
