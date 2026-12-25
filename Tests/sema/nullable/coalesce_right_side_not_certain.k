// The right side of '??' runs only where the left one is null, so what it proves or assigns
// is not certain after it. A write it may make is. The left one holds a value where the
// right side does not run.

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

fn left_by_a_return(a: i32?) -> i32 {
    var n = a ?? ({ return 0; 1 })
    return n + a
}

fn left_by_a_panic(a: i32?) -> i32 {
    var n = a ?? crash!("none")
    return n + a
}

fn left_by_a_break(a: i32?) -> i32 {
    var i = 0
    while i < 3 {
        var n = a ?? ({ break; 1 })
        i += n + a
    }

    return i
}

fn given_a_value(start: i32?) -> i32 {
    var a = start
    var n = a ?? ({ a = 5; 1 })
    return n + a
}

fn given_the_value(start: i32?) -> i32 {
    var a = start
    var n = a ?? (a = 5)
    return a + (n ?? 0)
}

fn given_none(start: i32?) -> i32 {
    var a = start
    var n = a ?? ({ a = null; 1 })
    return n + a
    // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'a' may be null here
}

fn left_as_it_was(a: i32?) -> i32 {
    var n = a ?? 1
    return n + a
    // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'a' may be null here
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
