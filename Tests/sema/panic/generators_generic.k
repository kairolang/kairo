// A generator whose panic set names a generic parameter. A call reads the
// set at its arguments, as a generic function's set is read: the handle is
// `PanicYield<T, E...>` over the set at the instance, in canonical order, two
// elements that are one type at the instance being one. A method of a
// generic class reads it through the receiver. In a generic body the handle
// keeps the body's own parameters, and a loop over it or `next()` may panic
// with them.

struct E1 { var code: i32 }
struct E2 {}

fn <E> raising(n: i32, e: E) panic(E) -> yield i32 {
    if n < 0 { panic e }
    yield n
}

fn <E> with_e1(n: i32, e: E) panic(E, E1) -> yield i32 {
    if n < 0 { panic e }
    if n == 0 { panic E1 { code: 0 } }
    yield n
}

class <E> Src {
    var n: i32
    fn Src(self, n: i32) { self.n = n }
    fn items(self, e: E) panic(E) -> yield i32 {
        if self.n < 0 { panic e }
        yield self.n
    }
}

// --- accepted -------------------------------------------------------------

fn caught() -> i32 {
    var s: i32 = 0
    try { for x in raising(1, E1 { code: 1 }) { s += x } } catch e: E1 { s = e.code }
    var g: PanicYield<i32, E2> = raising(2, E2 {})
    try { var v? = g.next() } catch e: E2 { s = 0 }
    return s
}

fn collapsed() panic(E1) -> i32 {
    var g: PanicYield<i32, E1> = with_e1(1, E1 { code: 2 })
    var v? = g.next()
    return 0
}

fn two() panic(E1, E2) -> i32 {
    var g = with_e1(1, E2 {})
    for x in g { return x }
    return 0
}

fn method(s: Src<E2>) panic(E2) -> i32 {
    for x in s.items(E2 {}) { return x }
    return 0
}

fn <E> forward(n: i32, e: E) panic(E) -> i32 {
    var s: i32 = 0
    for x in raising(n, e) { s += x }
    return s
}

fn <E> drive(g: PanicYield<i32, E>) panic(E) -> i32 {
    var s: i32 = 0
    for x in g { s += x }
    return s
}

fn uses() -> i32 {
    var a = try forward(1, E1 { code: 3 }) catch => 0
    var b = try drive(raising(2, E2 {})) catch => 0
    return a + b
}

// --- rejected -------------------------------------------------------------

fn uncaught() -> i32 {
    for x in raising(1, E1 { code: 1 }) { return x }
    return 0
}

fn outside_set() panic(E1) -> i32 {
    var g = raising(1, E2 {})
    var v? = g.next()
    return 0
}

fn wrong_handle() -> i32 {
    var g: PanicYield<i32, E1> = raising(1, E2 {})
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: generators_generic.k:80:14: error [SC221E]: unhandled panic: 'raising' may panic with 'E1', and 'uncaught' is not marked 'panic'
// CHECK: generators_generic.k:80:14: note [SC221N]: or put the loop in a 'try' and handle it there
// CHECK: generators_generic.k:86:14: error [SC221E]: 'E2' is not in the declared panic set of 'outside_set'
// CHECK: generators_generic.k:91:34: error [SC028E]: cannot convert 'PanicYield<i32, E2>' to 'PanicYield<i32, E1>'
