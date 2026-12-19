// A range of a vector or an array (`v[i..j]`) is a slice that views it, so
// returning one of a local or a by-value parameter dangles as returning the
// whole of it as a slice does. A range of the caller's vector, or of a
// slice, is accepted.

struct H {
    var v: [i32]
}

fn whole(a: i32) -> [const i32;] {
    var v: [i32] = [a, a + 1]
    return v[0..2]
}

fn from(a: i32) -> [const i32;] {
    var v: [i32] = [a, a + 1]
    return v[1..]
}

fn upto(a: i32) -> [const i32;] {
    var v: [i32] = [a, a + 1]
    return v[..1]
}

fn array() -> [const i32;] {
    var a = [1, 2, 3]
    return a[0..2]
}

fn param(v: [i32]) -> [const i32;] {
    return v[0..1]
}

fn field() -> [const i32;] {
    var h = H { v: [1, 2] }
    return h.v[0..1]
}

fn through_local(a: i32) -> [const i32;] {
    var v: [i32] = [a, a + 1]
    var s        = v[0..2]
    return s
}

fn ok_lent(const v: [i32]) -> [const i32;] {
    return v[0..1]
}

fn ok_slice(s: [i32;]) -> [const i32;] {
    return s[0..1]
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: range_view_of_local_returned.k:12:12: error [SC484E]: a slice that borrows 'v' is returned from the function, but 'v' is destroyed at the end of its block
// CHECK-NEXT: range_view_of_local_returned.k:12:12: note [I900N]: the slice borrows 'v' here
// CHECK: range_view_of_local_returned.k:17:12: error [SC484E]: a slice that borrows 'v' is returned from the function, but 'v' is destroyed at the end of its block
// CHECK: range_view_of_local_returned.k:22:12: error [SC484E]: a slice that borrows 'v' is returned from the function, but 'v' is destroyed at the end of its block
// CHECK: range_view_of_local_returned.k:27:12: error [SC484E]: a slice that borrows 'a' is returned from the function, but 'a' is destroyed at the end of its block
// CHECK: range_view_of_local_returned.k:31:12: error [SC484E]: a slice that borrows 'v' is returned from the function, but 'v' is destroyed when the function returns
// CHECK: range_view_of_local_returned.k:36:12: error [SC484E]: a slice that borrows 'h' is returned from the function, but 'h' is destroyed at the end of its block
// CHECK: range_view_of_local_returned.k:42:12: error [SC484E]: a slice that borrows 'v' is returned from the function, but 'v' is destroyed at the end of its block
