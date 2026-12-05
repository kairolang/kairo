// A bare `NAME!` no macro table knows, in a file that imports no C or C++
// header, is an unknown macro: R013E once, and the parser recovers at it
// with no second error.

fn main() -> i32 {
    return NOPE!
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: unknown_bare_macro_no_ffi.k:6:12: error [R013E]: unknown macro 'NOPE!' (macros must be defined or imported before use)
// RUN: { %kairo %s --dump-preprocessed 2>&1 || true; } | %FileCheck %s --check-prefix=PP
// PP: return <unknown_macro>
