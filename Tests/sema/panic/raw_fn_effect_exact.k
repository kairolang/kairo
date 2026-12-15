// A raw `unsafe fn` is one machine word: it holds no wrapper that could widen
// a panic effect, and a panicking function returns a different type than a
// plain one. So a raw function converts to a raw type of the same panic set
// only, in either direction. A `fn` value takes the wider set through its
// wrapper (subsets.k).

fn quiet() -> i32 {
    return 1
}

fn narrow() panic(i32) -> i32 {
    return 2
}

fn wide() panic(i32, bool) -> i32 {
    return 3
}

fn conversions() -> i32 {
    var a: unsafe fn() panic(i32, bool) -> i32 = unsafe narrow
    var b: unsafe fn() panic(i32) -> i32       = unsafe wide
    var c: unsafe fn() panic(i32) -> i32       = unsafe quiet
    var d: unsafe fn() panic(i32) -> i32       = unsafe narrow
    var e: unsafe fn() -> i32                  = unsafe quiet
    var f: fn() panic(i32, bool) -> i32        = unsafe narrow
    var g: fn() panic(i32, bool) -> i32        = narrow
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: raw_fn_effect_exact.k:20:{{[0-9]+}}: error [SC028E]: cannot convert 'unsafe fn () panic(i32) -> i32' to 'unsafe fn () panic({{i32, bool|bool, i32}}) -> i32': a raw 'unsafe fn' keeps its panic set exactly
// CHECK-DAG: raw_fn_effect_exact.k:21:{{[0-9]+}}: error [SC028E]: cannot convert 'unsafe fn () panic({{i32, bool|bool, i32}}) -> i32' to 'unsafe fn () panic(i32) -> i32': a raw 'unsafe fn' keeps its panic set exactly
// CHECK-DAG: raw_fn_effect_exact.k:22:{{[0-9]+}}: error [SC028E]: cannot convert 'unsafe fn () -> i32' to 'unsafe fn () panic(i32) -> i32': a raw 'unsafe fn' keeps its panic set exactly
