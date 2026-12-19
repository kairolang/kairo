// An address of a local assigned to a static, or to a variable declared
// outside the local's block, dangles once that block ends, unless the
// variable is used again before then, which may put it back. A local
// assigned one in the local's own block holds it, so returning it dangles.

static g: *i32? = &null

struct Node {
    var p: *i32? = &null
}

fn to_static() {
    var n = 1
    g = &n
}

fn to_outer() -> i32 {
    var p: *i32? = &null
    {
        var n = 1
        p = &n
    }

    return 0
}

fn to_outer_field() {
    var node = Node {}
    {
        var n = 1
        node.p = &n
    }
}

fn through_local() {
    var n  = 1
    var *q = &n
    g = q
}

fn assigned_then_returned(q: *i32) -> *i32 {
    var n  = 1
    var *p = q
    p = &n
    return p
}

fn ok_reset() {
    var n = 1
    g = &n
    g = &null
}

fn ok_same_block() -> i32 {
    var a  = 1
    var b  = 2
    var *p = &a
    p = &b
    return *p
}

fn ok_static_target() {
    static k: i32 = 1
    g = &k
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: address_stored_by_assignment.k:14:9: error [SC484E]: a pointer that borrows 'n' is stored to the static variable 'g', but 'n' is destroyed at the end of its block
// CHECK-NEXT: address_stored_by_assignment.k:14:10: note [I900N]: the pointer borrows 'n' here
// CHECK: address_stored_by_assignment.k:21:13: error [SC484E]: a pointer that borrows 'n' is stored to 'p', which is declared outside the block of 'n', but 'n' is destroyed at the end of its block
// CHECK: address_stored_by_assignment.k:31:18: error [SC484E]: a pointer that borrows 'n' is stored through 'node', which is declared outside the block of 'n', but 'n' is destroyed at the end of its block
// CHECK: address_stored_by_assignment.k:38:9: error [SC484E]: a pointer that borrows 'n' is stored to the static variable 'g', but 'n' is destroyed at the end of its block
// CHECK: address_stored_by_assignment.k:45:12: error [SC484E]: a pointer that borrows 'n' is returned from the function, but 'n' is destroyed at the end of its block
