// An `ffi` export keeps the name it exports, so an unsafe one cannot be
// named apart from a safe function of its name, and a C++ caller would rank
// the two by parameters alone. That is an error, with a note at the safe
// function.

fn scale(x: i64) -> i64 { return x }
ffi "c++" fn scale(x: i32) unsafe -> i32 { return x * 2 }

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
//
// CHECK: unsafe_overload_ffi_export.k:7:11: error [R001E]: 'scale' is an unsafe 'ffi' export beside a safe function of its name: C++ callers could not tell the two apart
// CHECK-NEXT: unsafe_overload_ffi_export.k:6:1: note [R001N]: the safe function is declared here
