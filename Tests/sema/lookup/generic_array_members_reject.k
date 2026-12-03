// A fixed array whose element is a type parameter misses a member the way
// a concrete array does: a member only a vector has is the fixed-size
// error, a mutating member on a const array is the const view's miss, and
// a name nothing declares is the plain miss.

fn <T> grow(@inout a: [T; 4]) {
    a.clear()
}

fn <T> turn(const a: [T; 4]) {
    a.reverse()
}

fn <T> odd(const a: [T; 4]) {
    a.frobnicate()
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: generic_array_members_reject.k:7:7: error [R025E]: no member named 'clear' in '[T; 4]': an array has a fixed size
// CHECK-NEXT: note [I900N]: 'clear' is a member of the vector '[T]', whose length can change; declare a vector to grow or shrink it
// CHECK: generic_array_members_reject.k:11:7: error [R025E]: no member named 'reverse' in a const '[T; 4]': it is viewed as '[const T;]', which has none
// CHECK: generic_array_members_reject.k:15:7: error [R025E]: no member named 'frobnicate' in '[T; 4]'
