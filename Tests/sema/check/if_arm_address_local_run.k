// An `if` expression whose arms are addresses of locals, read inside their
// block, and one whose arms are the caller's pointers, returned.

fn pick(c: bool) -> i32 {
    var a  = 1
    var b  = 2
    var *p = if (c) => (&a) else => (&b)
    return *p
}

fn copied(c: bool) -> i32 {
    var a  = 10
    var b  = 20
    var *p = if (c) => (&a) else => (&b)
    var k  = *p
    return k
}

fn either(c: bool, p: *i32, q: *i32) -> *i32 {
    return if (c) => (p) else => (q)
}

fn main() -> i32 {
    var x = 100
    var y = 200
    return pick(true) + pick(false) + copied(false) + *either(false, &x, &y) - 200
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not="error ["
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 23
