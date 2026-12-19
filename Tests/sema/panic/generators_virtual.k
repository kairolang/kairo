// A `panic` generator may be a virtual method. An override returns its base
// method's result whatever its own set, so a call of it, through the base or
// through the derived type, makes the base's handle, and the steps of that
// handle may panic with the base's set. An override's set is held to the
// base's as any override's is (SC208E), and an override that does not panic
// returns the base's handle too.

struct E1 { var code: i32 }
struct E2 {}
struct E3 {}

class Base {
    virtual fn items(self, n: i32) panic(E1) -> yield i32 {
        if n < 0 { panic E1 { code: n } }
        yield n
    }
}

class Same derives Base {
    override fn items(self, n: i32) panic(E1) -> yield i32 {
        if n < 0 { panic E1 { code: n + 1 } }
        yield n + 1
    }
}

class Quiet derives Base {
    override fn items(self, n: i32) -> yield i32 { yield 7 }
}

// --- accepted -------------------------------------------------------------

fn through_base(b: *Base) -> i32 {
    try { for x in b->items(1) { return x } } catch e: E1 { return e.code }
    return 0
}

fn direct(s: Same, q: Quiet) panic(E1) -> i32 {
    var g: PanicYield<i32, E1> = s.items(1)
    var h: PanicYield<i32, E1> = q.items(2)
    var a? = g.next()
    for x in h { return x }
    return 0
}

// --- rejected -------------------------------------------------------------

class Wider derives Base {
    override fn items(self, n: i32) panic(E3) -> yield i32 { yield n }
}

fn uncaught(q: Quiet) -> i32 {
    for x in q.items(1) { return x }
    return 0
}

fn outside_set(b: *Base) panic(E2) -> i32 {
    var g = b->items(1)
    var v? = g.next()
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: generators_virtual.k:48:{{[0-9]+}}: error [SC208E]: 'E3' is not in the panic set of 'Base::items', which this overrides; an override's set must be a subset of it
// CHECK: generators_virtual.k:13:5: note [SC208N]: 'Base::items' is declared here
// CHECK: generators_virtual.k:52:14: error [SC221E]: unhandled panic: 'items' may panic with 'E1', and 'uncaught' is not marked 'panic'
// CHECK: generators_virtual.k:52:14: note [SC221N]: or put the loop in a 'try' and handle it there
// CHECK: generators_virtual.k:58:14: error [SC221E]: 'E1' is not in the declared panic set of 'outside_set'
