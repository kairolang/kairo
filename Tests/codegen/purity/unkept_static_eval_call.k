// A call of an `eval fn` is a constant when what it is given is one. A
// `static` local that starts with a call on a run-time value gets its value
// from the first call, which a function that promised `@pure` may not do. The
// same holds for a field's default that reads the field beside it.

import self::inputs::unkept::static_eval_call::*

@pure
fn of_a_call() -> i32 {
    static s: i32 = twice(next())
    return s
}

@pure
fn of_a_choice() -> i32 {
    static s: i32 = twice(if level > 1 => 1 else => 2)
    return s
}

@pure
fn of_a_field() -> i32 {
    static s: i32 = spread(Span { from: level, to: 9 })
    return s
}

struct Pair {
    var a: i32 = 1
    var b: i32 = a + 1
}

struct Far {
    var a: i32 = 1
    var b: i32 = a + level
}

@pure
fn beside_a_given_one() -> i32 {
    static t: Pair = Pair { a: level }
    return t.b
}

@pure
fn beside_a_global() -> i32 {
    static t: Far = Far {}
    return t.b
}

class Counter {
    pub var n: i32 = 3

    pub fn Counter(self) { }

    @pure
    pub fn kept(const self) -> i32 {
        static s: i32 = self.n
        return s
    }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: unkept_static_eval_call.k:10:{{[0-9]+}}: error [SC200E]: 'of_a_call' is @pure, so it cannot initialize 's' on its first call
// CHECK: unkept_static_eval_call.k:10:{{[0-9]+}}: error [SC200E]: 'of_a_call' is @pure, so it cannot call 'next'
// CHECK: unkept_static_eval_call.k:16:{{[0-9]+}}: error [SC200E]: 'of_a_choice' is @pure, so it cannot initialize 's' on its first call
// CHECK: unkept_static_eval_call.k:22:{{[0-9]+}}: error [SC200E]: 'of_a_field' is @pure, so it cannot initialize 's' on its first call
// CHECK: unkept_static_eval_call.k:38:{{[0-9]+}}: error [SC200E]: 'beside_a_given_one' is @pure, so it cannot initialize 't' on its first call
// CHECK: unkept_static_eval_call.k:44:{{[0-9]+}}: error [SC200E]: 'beside_a_global' is @pure, so it cannot initialize 't' on its first call
// CHECK: unkept_static_eval_call.k:55:{{[0-9]+}}: error [SC200E]: '{{[A-Za-z:]*}}kept' is @pure, so it cannot initialize 's' on its first call
