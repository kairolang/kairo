struct <T> Tail {
    @fieldwidth(3) var a: u32
    var              b: T
}

struct <T> Boxed {
    @fieldwidth(3) var a: u32
    var              b: *T?
}

fn main() -> i32 {
    var t = Boxed<void> { a: 1, b: null }
    return t.a as i32 - 1
}

// A field of a parameter's type is zero-sized in some instances, and its
// offset is then counted from the end of the field before it. A bit-field has
// no such place, so the two don't share a record. A pointer to T is no such field.
// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: :2:{{[0-9]+}}: error [SC477E]: {{.*}}a record with a field that may be zero-sized ('b' of type 'T')
