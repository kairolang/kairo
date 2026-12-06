// A generator that may panic with a declared set returns a handle that
// carries the set, `PanicYield<T, E...>`: held in a variable or a field,
// passed, returned. The call makes the handle and cannot panic. Its steps
// do, `next()` and each turn of a `for` loop, with the set of the handle,
// under the rules of any call that may panic.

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

class Box {
    var g: PanicYield<i32, E1>
    fn Box(self, g: PanicYield<i32, E1>) { self.g = move(g) }
}

// --- accepted -------------------------------------------------------------

fn held() -> i32 {
    var g = declared(3)
    try {
        for x in g { return x }
        var v? = g.next()
    } catch e: E1 { return e.code }
    return 0
}

fn passed(g: PanicYield<i32, E1>) panic(E1) -> i32 {
    for x in g { return x }
    return 0
}

fn returned() -> PanicYield<i32, E1> {
    return declared(1)
}

fn calls_all() panic(E1) -> i32 {
    var s: i32 = passed(declared(2))
    var g = returned()
    var v? = g.next()
    var b = Box(declared(4))
    var w? = b.g.next()
    var q? = try g.next() catch => null
    return s
}

fn forwarded(g: PanicYield<i32, E1>) -> i32 {
    var h = try passed(g) catch => 0
    return h
}

// --- rejected -------------------------------------------------------------

fn uncaught_next() -> i32 {
    var g = declared(1)
    var v? = g.next()
    return 0
}

fn uncaught_loop(g: PanicYield<i32, E1>) -> i32 {
    for x in g { return x }
    return 0
}

fn outside_set() panic(E2) -> i32 {
    var g = declared(1)
    var v? = g.next()
    return 0
}

fn held_inferred() panic(E2) -> i32 {
    var g = inferred(1)
    return 0
}

fn through_pointer(g: *PanicYield<i32, E1>) -> i32 {
    var v? = g->next()
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: generators_stored.k:64:14: error [SC221E]: unhandled panic: 'next' may panic with 'E1', and 'uncaught_next' is not marked 'panic'
// CHECK: generators_stored.k:64:14: note [SC221N]: or handle it here
// CHECK: generators_stored.k:69:14: error [SC221E]: unhandled panic: this 'for' loop may panic with 'E1', and 'uncaught_loop' is not marked 'panic'
// CHECK: generators_stored.k:69:14: note [SC221N]: or put the loop in a 'try' and handle it there
// CHECK: generators_stored.k:75:14: error [SC221E]: 'E1' is not in the declared panic set of 'outside_set'
// CHECK: generators_stored.k:80:13: error [SC116E]: a call of a generator that may panic, outside the header of a 'for' loop, is not yet supported
// CHECK: generators_stored.k:85:14: error [SC221E]: unhandled panic: 'next' may panic with 'E1', and 'through_pointer' is not marked 'panic'
// CHECK: generators_stored.k:85:14: note [SC221N]: or handle it here
