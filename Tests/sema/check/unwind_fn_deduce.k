// `@unwind(never)` takes part in deduction as `noexcept` does in C++: a pointer
// that may unwind deduces no `@unwind(never)` parameter, an `@unwind(never)` one
// deduces a plain parameter, and inside another type the two are the same type or
// no match.

struct <T> Box {
    var v: T
}

fn <T> strict_(f: @unwind(never) unsafe fn(T) -> T, x: T) -> T {
    return unsafe f(x)
}

fn <T> loose(f: unsafe fn(T) -> T, x: T) -> T {
    return unsafe f(x)
}

fn <T> boxed(b: Box<unsafe fn(T) -> T>, x: T) -> T {
    return unsafe b.v(x)
}

fn twice(x: i32) -> i32 {
    return 2 * x
}

fn use(may: unsafe fn(i32) -> i32, never: @unwind(never) unsafe fn(i32) -> i32) {
    strict_(never, 1)
    strict_(twice, 1)
    loose(never, 1)
    loose(may, 1)
    boxed(Box { v: may }, 1)
    strict_(may, 1)
    boxed(Box { v: never }, 1)
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: unwind_fn_deduce.k:32:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'strict_'
// CHECK: unwind_fn_deduce.k:33:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'boxed'
