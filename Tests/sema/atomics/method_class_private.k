// The class that declares the methods of an atomic is the library's own: a
// program cannot write its name, as a type, a base, an argument or a value.

struct <T> Box {
    var v: *T? = null
}

class Mine derives Atomic<i64, i64> { }

fn taken(p: *Atomic<i64, i64>) { }

fn main() -> i32 {
    var a: Box<Atomic<i64, i64>>
    var b                        = Atomic<i64, i64>()
    var c                        = Atomic<i64, i64>::load
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only --cmax-errors=0 %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: :8:20: error [R021E]: unknown type name 'Atomic'
// CHECK: :10:14: error [R021E]: unknown type name 'Atomic'
// CHECK: :13:16: error [R021E]: unknown type name 'Atomic'
// CHECK: :14:36: error [R020E]: use of undeclared identifier 'Atomic'
// CHECK: :15:36: error [R020E]: use of undeclared identifier 'Atomic'
