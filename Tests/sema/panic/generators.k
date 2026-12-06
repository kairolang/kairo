// A generator may panic. What leaves it leaves the `for` loop that drives it,
// as a panic of the function the loop is in, under the rules of any call that
// may panic: caught by a `try` around the loop, or in the function's set, or
// SC221E. The loop is the site: a generator that may panic is called in the
// header of a `for` loop and nowhere else (SC116E).

struct E1 { var code: i32 }
struct E2 {}

fn may(n: i32) panic(E1) -> i32 {
    if n > 2 { panic E1 { code: n } }
    return n
}

// --- accepted -------------------------------------------------------------

fn declared(n: i32) panic(E1) -> yield i32 {
    if n < 0 { panic E1 { code: n } }
    yield may(n)
}

fn inferred(n: i32) panic -> yield i32 {
    yield may(n)
    panic E2 {}
}

class R {
    var n: i32
    fn op in (self) panic(E1) -> yield i32 {
        yield self.n
        panic E1 { code: 1 }
    }
}

fn caught(r: R) -> i32 {
    var s: i32 = 0
    try { for x in declared(1) { s += x } } catch e: E1 { s = e.code }
    try { for x in r { s += x } } catch { s = 0 }
    try { for x in inferred(1) { s += x } } catch e: E1 { s = 1 } catch e: E2 { s = 2 }
    return s
}

fn passed_on(r: R) panic(E1) -> i32 {
    var s: i32 = 0
    for x in declared(1) { s += x }
    for x in r { if x > 3 { break } }
    return s
}

fn passed_on_inferred() panic -> i32 {
    for x in inferred(1) { return x }
    return 0
}

fn catches_inside(n: i32) -> yield i32 {
    try { yield may(n) } catch { yield 0 }
}

// --- rejected -------------------------------------------------------------

fn uncaught() -> i32 {
    var s: i32 = 0
    for x in declared(1) { s += x }
    return s
}

fn uncaught_op(r: R) -> i32 {
    for x in r { return x }
    return 0
}

fn one_arm_short() -> i32 {
    try { for x in inferred(1) { return x } } catch e: E1 { return 1 }
    return 0
}

fn leaks(n: i32) -> yield i32 {
    for x in declared(n) { yield x }
}

fn outside_set(n: i32) panic(E1) -> yield i32 {
    for x in inferred(n) { yield x }
}

fn held() panic(E1, E2) -> i32 {
    var g = inferred(3)
    return 0
}

fn as_value() -> i32 {
    var f = declared
    return 0
}

interface Src {
    fn items(self) panic(E1) -> yield i32
}

class V {
    virtual fn items(self) panic(E1) -> yield i32 { yield 1 }
}

fn <T> names_param(x: T) panic(T) -> yield i32 { yield 1 }

eval fn at_compile_time() panic(E1) -> yield i32 { yield 1 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: generators.k:63:14: error [SC221E]: unhandled panic: 'declared' may panic with 'E1', and 'uncaught' is not marked 'panic'
// CHECK: generators.k:63:14: note [SC221N]: or put the loop in a 'try' and handle it there
// CHECK: generators.k:68:14: error [SC221E]: unhandled panic: this operator may panic with 'E1', and 'uncaught_op' is not marked 'panic'
// CHECK: generators.k:73:20: error [SC221E]: unhandled panic: 'inferred' may panic with 'E2', and 'one_arm_short' is not marked 'panic'
// CHECK: generators.k:78:14: error [SC221E]: unhandled panic: 'declared' may panic with 'E1', and 'leaks' is not marked 'panic'
// CHECK: generators.k:82:14: error [SC221E]: 'E2' is not in the declared panic set of 'outside_set'
// CHECK: generators.k:86:13: error [SC116E]: a call of a generator that may panic, outside the header of a 'for' loop, is not yet supported
// CHECK: generators.k:91:13: error [SC116E]: a generator that may panic, used as a value, is not yet supported
// CHECK: generators.k:96:20: error [SC116E]: a 'panic' generator as an interface requirement is not yet supported
// CHECK: generators.k:100:28: error [SC116E]: a 'panic' virtual generator is not yet supported
// CHECK: generators.k:103:26: error [SC116E]: a generator whose panic set names a generic parameter is not yet supported
// CHECK: generators.k:105:27: error [SC116E]: a 'panic' 'eval' generator is not yet supported
