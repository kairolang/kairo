// Each arm of a `match` or a `try` expression is returned as the expression
// is, so an address of a local in any arm dangles.

enum E {
    A,
    B,
}

struct Miss {
    var code: i32
}

fn find(q: *i32) panic(Miss) -> *i32 {
    if *q == 0 {
        panic Miss { code: 1 }
    }

    return q
}

fn both(e: E) -> *i32 {
    var a = 1
    var b = 2
    return match e { case E::A => &a  case E::B => &b }
}

fn one(e: E, q: *i32) -> *i32 {
    var c = 1
    return match e { case E::A => q  default => &c }
}

fn through_local(e: E, q: *i32) -> *i32 {
    var d  = 1
    var *p = match e { case E::A => &d  default => q }
    return p
}

fn caught(q: *i32) -> *i32 {
    var f = 1
    return try find(q) catch => &f
}

fn ok_lent(e: E, p: *i32, q: *i32) -> *i32 {
    return match e { case E::A => p  case E::B => q }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: match_arm_address_returned.k:24:12: error [SC484E]: a pointer that borrows 'a' is returned from the function, but 'a' is destroyed at the end of its block
// CHECK: match_arm_address_returned.k:29:12: error [SC484E]: a pointer that borrows 'c' is returned from the function, but 'c' is destroyed at the end of its block
// CHECK: match_arm_address_returned.k:35:12: error [SC484E]: a pointer that borrows 'd' is returned from the function, but 'd' is destroyed at the end of its block
// CHECK: match_arm_address_returned.k:40:12: error [SC484E]: a pointer that borrows 'f' is returned from the function, but 'f' is destroyed at the end of its block
