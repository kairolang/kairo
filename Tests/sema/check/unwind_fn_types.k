// `@unwind` and `@unwind(never)` on function types and functions. A raw
// `unsafe fn` that may unwind does not convert to `@unwind(never) unsafe fn`
// by itself, and neither does the name of an `@unwind` function. No other
// word is an argument, the two do not go together, and `@unwind` on a `fn`
// value type is not implemented. `@no_unwind` is the older spelling of
// `@unwind(never)`, a warning.

@unwind fn through(x: i32) -> i32 = x

@no_unwind fn old(x: i32) -> i32 = x

@unwind @unwind(never) fn both(x: i32) -> i32 = x

fn need(f: @unwind(never) unsafe fn(i32) -> i32) { }

fn take(a: unsafe fn(i32) -> i32) {
    var b: @unwind(never) unsafe fn(i32) -> i32 = a
    var c: @unwind(never) unsafe fn(i32) -> i32 = through
    var d = a as @unwind(never) unsafe fn(i32) -> i32
    var e = unsafe (a as @unwind(never) unsafe fn(i32) -> i32)
    var f: unsafe fn(i32) -> i32 = through
    var g: @unwind unsafe fn(i32) -> i32 = through
    var h: @unwind(never) fn(i32) -> i32 = old
    need(through)
}

fn words(
    a: @unwind(banana) unsafe fn(i32),
    b: @unwind @unwind(never) unsafe fn(i32),
    c: @unwind fn(i32),
    d: @no_unwind unsafe fn(i32),
) { }

fn plain(x: i32) -> i32 = x

@unwind(never) fn kept(x: i32) -> i32 = x

fn under_funwind() {
    var i: @unwind(never) unsafe fn(i32) -> i32 = plain
    var j: @unwind(never) unsafe fn(i32) -> i32 = kept
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: unwind_fn_types.k:10:{{[0-9]+}}: warning [SC001W]: write '@unwind(never)' in place of '@no_unwind'
// CHECK-DAG: fix-it:"{{.*}}unwind_fn_types.k":{10:1-10:11}:"@unwind(never)"
// CHECK-DAG: unwind_fn_types.k:12:{{[0-9]+}}: error [SC267E]: 'both' is marked both '@unwind' and '@unwind(never)'
// CHECK-DAG: unwind_fn_types.k:17:{{[0-9]+}}: error [SC028E]: cannot convert 'unsafe fn (i32) -> i32' to '@unwind(never) unsafe fn (i32) -> i32': it may unwind
// CHECK-DAG: unwind_fn_types.k:18:{{[0-9]+}}: error [SC028E]: cannot convert 'unsafe fn (i32) -> i32' to '@unwind(never) unsafe fn (i32) -> i32': it may unwind
// CHECK-DAG: unwind_fn_types.k:19:{{[0-9]+}}: error [SC023E]: cast to '@unwind(never) unsafe fn (i32) -> i32' requires an unsafe context
// CHECK-DAG: unwind_fn_types.k:24:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'need'
// CHECK-DAG: unwind_fn_types.k:28:{{[0-9]+}}: error [SC144E]: '@unwind' takes no argument or one of: never
// CHECK-DAG: unwind_fn_types.k:29:{{[0-9]+}}: error [SC267E]: this type is marked both '@unwind' and '@unwind(never)'
// CHECK-DAG: unwind_fn_types.k:30:{{[0-9]+}}: error [SC116E]: '@unwind' on a 'fn' value type is not implemented
// CHECK-DAG: unwind_fn_types.k:31:{{[0-9]+}}: error [SC143E]: '@no_unwind' does not apply to a type
// Under -funwind the same, and a function without the attribute still converts
// by name (`under_funwind`).
// RUN: { %kairo %s --type-check-only -funwind 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
