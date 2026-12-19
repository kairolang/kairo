// Each arm of an `if` expression is a value of the result, so an arm that
// is the address or a view of a local dangles when the result is returned or
// kept past the local's block, whichever arm runs. The same arms used inside
// the block are accepted.

fn address(c: bool) -> *i32 {
    var a = 1
    var b = 2
    return if (c) => (&a) else => (&b)
}

fn one_arm(c: bool, q: *i32) -> *i32 {
    var a = 1
    return if (c) => (q) else => (&a)
}

fn else_if(c: i32, q: *i32) -> *i32 {
    var a = 1
    return if (c == 0) => (q) else if (c == 1) => (&a) else => (q)
}

fn view(c: bool) -> [const i32;] {
    var v: [i32] = [1, 2]
    var w: [i32] = [3]
    return if (c) => (v) else => (w)
}

fn through_local(c: bool, q: *i32) -> *i32 {
    var a  = 1
    var *p = if (c) => (&a) else => (q)
    return p
}

fn ok_caller(c: bool, p: *i32, q: *i32) -> *i32 {
    return if (c) => (p) else => (q)
}

fn ok_local(c: bool) -> i32 {
    var a  = 1
    var b  = 2
    var *p = if (c) => (&a) else => (&b)
    return *p
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: if_arm_address_returned.k:9:12: error [SC484E]: a pointer that borrows 'a' is returned from the function, but 'a' is destroyed at the end of its block
// CHECK-NEXT: if_arm_address_returned.k:9:24: note [I900N]: the pointer borrows 'a' here
// CHECK: if_arm_address_returned.k:14:12: error [SC484E]: a pointer that borrows 'a' is returned from the function, but 'a' is destroyed at the end of its block
// CHECK: if_arm_address_returned.k:19:12: error [SC484E]: a pointer that borrows 'a' is returned from the function, but 'a' is destroyed at the end of its block
// CHECK: if_arm_address_returned.k:25:12: error [SC484E]: a slice that borrows 'v' is returned from the function, but 'v' is destroyed at the end of its block
// CHECK: if_arm_address_returned.k:31:12: error [SC484E]: a pointer that borrows 'a' is returned from the function, but 'a' is destroyed at the end of its block
