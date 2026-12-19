// A `PanicYield`'s panic set is a set: the order it is written in and an
// element written twice do not make another type. Each handle below is
// the handle `two` returns.
struct E1 { var code: i32 }
struct E2 { var why: i32 }

fn two(n: i32) panic(E1, E2) -> yield i32 {
    yield n
}

fn same_type() -> i32 {
    var a: PanicYield<i32, E1, E2>     = two(1)
    var b: PanicYield<i32, E2, E1>     = two(2)
    var c: PanicYield<i32, E1, E2, E1> = two(3)
    var d: PanicYield<i32, E2, E2, E1> = two(4)
    return 0
}

fn smaller_set() -> i32 {
    var e: PanicYield<i32, E1> = two(5)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: generators_set_identity.k:20:34: error [SC028E]: cannot convert 'PanicYield<i32, {{.*}}>' to 'PanicYield<i32, E1>'
