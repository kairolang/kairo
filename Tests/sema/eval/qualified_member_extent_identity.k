// Two lengths named through different instances of one generic record are
// different lengths: `Box<i16>::K` is not `Box<i64>::K`, so a pointer to
// one array does not convert to a pointer to the other.

class <T> Box {
    eval K: usize = sizeof(T)
}

fn take(p: *[i32; Box<i64>::K]) -> i32 {
    return 0
}

fn main() -> i32 {
    var a: [i32; Box<i64>::K]
    var b: [i32; Box<i16>::K]
    return take(&a) + take(&b)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: qualified_member_extent_identity.k:16:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'take'
// CHECK: cannot convert argument of type '*[i32; {{.*}}Box<i16>::K]' to parameter 'p' of type '*[i32; {{.*}}Box<i64>::K]'
