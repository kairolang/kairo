// A runtime array is never deduced as a generic argument, whatever the
// parameter's mode: no instance can be made for a type with no
// compile-time size. A fixed array still binds `const a: T`.
@no_inline
fn len_of(x: usize) -> usize {
    return x
}

fn <T> keep(a: T) -> i32 {
    return 0
}

fn <T> peek(const a: T) -> i32 {
    return 0
}

fn main() -> i32 {
    var n = len_of(3)
    var a: [i64; n]
    var f: [i64; 2] = [1, 2]
    return keep(a) + peek(a) + peek(f)
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: runtime_array_generic.k:21:17: error [SC413E]: a runtime-sized array cannot be a generic argument: it has no compile-time size
// CHECK: runtime_array_generic.k:9:13: note [SC413N]: 'a' takes its type from this argument; a slice, '[i64;]', can take the array
// CHECK: runtime_array_generic.k:21:27: error [SC413E]: a runtime-sized array cannot be a generic argument: it has no compile-time size
// CHECK: runtime_array_generic.k:13:13: note [SC413N]: 'a' takes its type from this argument; a slice, '[i64;]', can take the array
// RUN: %kairo --explain SC413E | %FileCheck %s --check-prefix=EXPLAIN
// EXPLAIN: a runtime array cannot be a generic argument
