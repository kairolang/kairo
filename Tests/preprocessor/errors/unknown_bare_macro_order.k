// The preprocessor decides what an unknown bare `NAME!` is at the end of
// the file's walk, because an `ffi import` after the use would make it a C
// macro use. With none, its R013E is reported then, and the diagnostics
// still come out in source order with the file's other preprocessor errors.

macro need!(x) { x }

fn main() -> i32 {
    var a = NOPE!
    var b = need!
    return OTHER!
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: unknown_bare_macro_order.k:9:13: error [R013E]: unknown macro 'NOPE!' (macros must be defined or imported before use)
// CHECK-NEXT: unknown_bare_macro_order.k:10:13: error [R006E]: macro 'need!' requires arguments; add '(...)'
// CHECK-NEXT: unknown_bare_macro_order.k:11:12: error [R013E]: unknown macro 'OTHER!' (macros must be defined or imported before use)
