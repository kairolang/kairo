// The right side of '??' runs only where the left one is null, so what it proves or assigns
// is not certain after it. A write it may make is.

fn taken(@inout x: i32?) -> i32 {
    x = null
    return 1
}

fn proven_by_unwrap(a: i32?, b: i32?) -> i32 {
    var n = a ?? unwrap!(b)
    return n + b
    // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b' may be null here
}

fn taken_on_the_right(a: i32?, start: i32) -> i32 {
    var b: i32? = start
    var n       = a ?? taken(&b)
    return n + b
    // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b' may be null here
}

fn proven_before(a: i32?, b: i32?) -> i32 {
    if b? {
        return (a ?? 1) + b
    }

    return 0
}

fn proven_on_both_sides(a: i32?, b: i32?) -> i32 {
    var n = unwrap!(b) + (a ?? unwrap!(b))
    return n + b
}

fn held(n: i32) -> i32? {
    return n
}

fn proven_on_the_left(b: i32?) -> i32 {
    var n = held(unwrap!(b)) ?? 3
    return n + b
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
