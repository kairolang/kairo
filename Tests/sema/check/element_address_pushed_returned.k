// A container a function returns takes the addresses it was handed along, so
// the address of an element of a vector that dies with the function dangles.
// A container taken by value is the function's own, as a local is.

fn of_param(v: [i32]) -> [*const i32] {
    var out: [*const i32]
    out.push(const &v[0])
    return out
}

fn of_local() -> [*const i32] {
    var a:   [i32]        = [1, 2]
    var out: [*const i32] = []
    out.push(const &a[1])
    return out
}

fn into_param(p: [*const i32], w: [i32]) -> [*const i32] {
    p.push(const &w[0])
    return p
}

fn number() -> [*const i32] {
    var n                 = 1
    var out: [*const i32] = []
    out.push(const &n)
    n += 1
    return out
}

fn ok_lent(const v: [i32]) -> [*const i32] {
    var out: [*const i32] = []
    out.push(const &v[0])
    return out
}

fn ok_cleared(v: [i32]) -> [*const i32] {
    var out: [*const i32] = []
    out.push(const &v[0])
    out.clear()
    return out
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: element_address_pushed_returned.k:8:12: error [SC484E]: a '{{\[\*const i32\]}}' that borrows 'v' is returned from the function, but 'v' is destroyed when the function returns
// CHECK: element_address_pushed_returned.k:15:12: error [SC484E]: a '{{\[\*const i32\]}}' that borrows 'a' is returned from the function, but 'a' is destroyed at the end of its block
// CHECK: element_address_pushed_returned.k:20:12: error [SC484E]: a '{{\[\*const i32\]}}' that borrows 'w' is returned from the function, but 'w' is destroyed when the function returns
// CHECK: element_address_pushed_returned.k:28:12: error [SC484E]: a '{{\[\*const i32\]}}' that borrows 'n' is returned from the function, but 'n' is destroyed at the end of its block
