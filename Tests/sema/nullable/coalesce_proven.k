// `y ?? z` reads as a `T` only where `z` is known to hold a value. It stays a
// `T?` otherwise, and a local made from it is one either way.

fn take(v: i32) -> i32 { return v }

fn unproven(a: i32?, b: i32?) -> i32 {
    return a ?? b
}

fn null_on_the_right(a: i32?) -> i32 {
    var n: i32? = null
    return a ?? n
}

fn lost_after_write(a: i32?, b: i32?) -> i32 {
    var c = b
    if c? {
        c = null
        return a ?? c
    }
    return 0
}

fn nested_left(a: (i32?)?, b: i32?) -> i32 {
    if b? { return a ?? b }
    return 0
}

fn local_is_nullable(a: i32?, b: i32?) -> i32 {
    if b? {
        var r = a ?? b
        r = null
        return take(r)
    }
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only --cmax-errors=0 %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: coalesce_proven.k:7:{{[0-9]+}}: error [SC028E]: cannot convert 'i32?' to 'i32'
// CHECK: coalesce_proven.k:12:{{[0-9]+}}: error [SC028E]: cannot convert 'i32?' to 'i32'
// CHECK: coalesce_proven.k:19:{{[0-9]+}}: error [SC028E]: cannot convert 'i32?' to 'i32'
// CHECK: coalesce_proven.k:25:{{[0-9]+}}: error [SC028E]:
// CHECK: coalesce_proven.k:33:{{[0-9]+}}: error [SC265E]: 'r' is always null here
