// A null check on `*p`, for an ordinary pointer `p`, does not narrow it: the
// pointee is no place the analysis follows. The error says so and names the
// fix, a copy in a local. A closure's `*x` is the captured variable and does
// narrow.

struct Node { pub var v: i32 = 1 }
struct Holder { pub var cache: Node? = null }

fn checked(p: *(i32?)) -> i32 {
    if (*p)? { return *p }
    return 0
}

fn operand(p: *(i32?)) -> i32 {
    if (*p)? { return *p + 1 }
    return 0
}

fn member(p: *(Node?)) -> i32 {
    if (*p)? { return (*p).v }
    return 0
}

fn field_of_field(p: *Holder) -> i32 {
    if (*p).cache? { return (*p).cache.v }
    return 0
}

fn copied(p: *(i32?)) -> i32 {
    var v? = *p
    if v? { return v }
    return 0
}

fn kept(p: *(i32?)) -> i32? {
    return *p
}

fn captured() -> i32 {
    var x: i32? = 3
    var f = fn ()|*x| -> i32 {
        if (*x)? { return *x }
        return 0
    }
    return f()
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only --cmax-errors=0 %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: deref_narrow.k:10:23: error [SC265E]: '*p' is nullable and no check narrows it: it goes through a dereference, which a null check does not follow; copy it to a local ('var c = *p') and check that
// CHECK: deref_narrow.k:15:23: error [SC265E]: '*p' is nullable and no check narrows it: it goes through a dereference
// CHECK: deref_narrow.k:20:24: error [SC265E]: '*p' is nullable and no check narrows it: it goes through a dereference
// CHECK: deref_narrow.k:25:{{[0-9]+}}: error [SC265E]: '(*p).cache' is nullable and no check narrows it: it goes through a dereference, which a null check does not follow; copy it to a local ('var c = (*p).cache') and check that
