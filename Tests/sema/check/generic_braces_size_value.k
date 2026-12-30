// `sizeof` is a `usize`, which converts to no other number type without `as`. In
// braces of a generic body it is that error for a specialization whose field has a
// fixed width, as it is in braces of the concrete type. The other instances take it.

struct <T> Size { var v: T; var k: usize }
struct <T> Size<*T> { var v: *T; var k: u128 }

fn <T> alone(t: T) -> Size<T> {
    return Size<T> { v: t, k: sizeof(T) }
}

fn <T> around(t: T, b: bool) -> Size<T> {
    return Size<T> { v: t, k: 1 + (if b => sizeof(T) else => 3) }
}

struct Own { var k: u128 }

fn own() -> Own {
    return Own { k: sizeof(i32) }
}

fn main() -> i32 {
    var y:     i32 = 1
    var taken      = alone(y).k + around(y, true).k
    var first      = alone(&y)
    var second     = around(&y, true)
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: generic_braces_size_value.k:19:21: error [SC028E]: cannot convert 'usize' to 'u128'
// CHECK: generic_braces_size_value.k:25:22: error [SC028E]: field 'k' of 'Size<*i32>' is a 'u128', and the braces give it a 'usize'
// CHECK: generic_braces_size_value.k:26:22: error [SC028E]: field 'k' of 'Size<*i32>' is a 'u128', and the braces give it a 'usize'
// CHECK-NOT: error
