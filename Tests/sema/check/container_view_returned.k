// A vector of slices that holds a view of a local is returned with that
// view in it, so it dangles once the local's block ends. A view of the
// caller's vector, and a container emptied before it leaves, are accepted.

fn pushed() -> [[i32;]] {
    var v:   [i32]    = [1]
    var out: [[i32;]] = []
    out.push(v)
    return out
}

fn pushed_range() -> [[const i32;]] {
    var v:   [i32]          = [1, 2]
    var out: [[const i32;]] = []
    out.push(v[0..1])
    return out
}

fn param(v: [i32]) -> [[i32;]] {
    var out: [[i32;]] = []
    out.push(v)
    return out
}

fn ok_lent(const v: [i32]) -> [[const i32;]] {
    var out: [[const i32;]] = []
    out.push(v)
    return out
}

fn ok_cleared() -> [[i32;]] {
    var v:   [i32]    = [1]
    var out: [[i32;]] = []
    out.push(v)
    out.clear()
    return out
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: container_view_returned.k:9:12: error [SC484E]: a '{{\[\[i32;\]\]}}' that borrows 'v' is returned from the function, but 'v' is destroyed at the end of its block
// CHECK-NEXT: container_view_returned.k:8:14: note [I900N]: the '{{\[\[i32;\]\]}}' borrows 'v' here
// CHECK: container_view_returned.k:16:12: error [SC484E]: a '{{\[\[const i32;\]\]}}' that borrows 'v' is returned from the function, but 'v' is destroyed at the end of its block
// CHECK: container_view_returned.k:22:12: error [SC484E]: a '{{\[\[i32;\]\]}}' that borrows 'v' is returned from the function, but 'v' is destroyed when the function returns
