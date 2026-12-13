// `void` is a type with one value, `()`. A `void` local needs no
// initializer, takes `()`, another `void` value or a `void` call, and is
// passed and returned like any other value.

fn effect() { }

fn pass(a: void) -> void {
    return a
}

fn keep(a: void, n: i32) -> i32 {
    return n
}

fn main() -> i32 {
    var u: void
    var v: void = ()
    var w = ()
    var x = effect()
    var y = pass(x)
    const z: void = v
    u = ()
    u = effect()
    pass(())
    pass(pass(u))
    var f: fn(void) -> void = pass
    f(w)
    var g = fn (a: void) -> void { return () }
    g(y)
    return keep(z, 0)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not="error [" --implicit-check-not="warning ["
