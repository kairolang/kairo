fn main() -> i32 {
    var a = u1
    return 0
}

// --- lit wiring -----------------------------------------------------------
// A private name of a library file is never suggested: the user can neither
// use it nor make it public. Builtin's hash code declares a private K1.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=R078N
// CHECK: did_you_mean_library_private.k:2:13: error [R020E]: use of undeclared identifier 'u1'
