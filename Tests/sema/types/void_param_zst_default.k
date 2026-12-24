// `()` is a default for a `void` parameter. Another zero-sized value is not:
// a default is no argument, so it keeps its own type and that type is not
// `void`.

struct Marker { }

fn skip(a: void = ()) { }

eval if defined!(BAD) {
    fn bad(a: void = Marker {}) { }
}

fn main() -> i32 {
    skip()
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty
// RUN: { %kairo %s --type-check-only -DBAD 2>&1 || true; } | %FileCheck %s --check-prefix=BAD
// CHECK-NOT: error
// BAD: void_param_zst_default.k:10:{{[0-9]+}}: error [SC028E]: cannot convert 'Marker' to 'void'
