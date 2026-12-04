// A fixed array whose length is a generic parameter misses a member the
// way a concrete array does: a member only a vector has is the fixed-size
// error, a mutating member on a const array is the const view's miss, and
// a name nothing declares is the plain miss.

fn <eval N: usize> grow() {
    var a: [i32; N] = [1, 2]
    a.push(3)
}

fn <eval N: usize> turn(const a: [i32; N]) {
    a.reverse()
}

fn <T, eval N: usize> odd(const a: [T; N + 1]) {
    a.frobnicate()
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: dependent_extent_members_reject.k:8:7: error [R025E]: no member named 'push' in '[i32; N]': an array has a fixed size
// CHECK-NEXT: note [I900N]: 'push' is a member of the vector '[i32]', whose length can change; declare a vector to grow or shrink it
// CHECK: dependent_extent_members_reject.k:12:7: error [R025E]: no member named 'reverse' in a const '[i32; N]': it is viewed as '[const i32;]', which has none
// CHECK: dependent_extent_members_reject.k:16:7: error [R025E]: no member named 'frobnicate' in '[T; (N + 1)]'
