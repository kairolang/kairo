// A run-time value as a generic value argument is no type, and a length
// that does not resolve is reported as such: neither becomes a runtime
// array.
class <eval N: usize> Buf { pub var v: i32 }

fn f(n: usize) {
    var z = Buf<n>()
    var q: [u8; Nope]
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK-DAG: runtime_array_classify_unresolved.k:7:17: error [R021E]: unknown type name 'n'
// CHECK-DAG: runtime_array_classify_unresolved.k:8:17: error [R020E]: use of undeclared identifier 'Nope'
