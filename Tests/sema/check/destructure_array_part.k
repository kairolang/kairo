// A plain binder of a destructuring declaration copies its part, and an array
// is not copyable (collections.mdx): SC083E at the binder, not clang's "array
// initializer must be an initializer list". A `*x` binder points at the part
// and a discard takes nothing, so both stay legal.

fn parts() -> i32 {
    var t: (i32, [i32; 2]) = (1, [2, 3])
    var (k, r) = t
    const (k2, r2) = t
    var (k3, *p) = t
    var (k4, _) = t
    var (_, *q) = t
    return k + k2 + k3 + k4
}

fn main() -> i32 {
    return parts()
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: destructure_array_part.k:8:{{[0-9]+}}: error [SC083E]: an array is not copyable; bind '*r' to point at the part
// CHECK: destructure_array_part.k:9:{{[0-9]+}}: error [SC083E]: an array is not copyable; bind '*r2' to point at the part
