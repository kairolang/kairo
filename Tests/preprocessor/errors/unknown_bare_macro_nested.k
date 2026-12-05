// An unknown bare `NOPE!` in a macro argument that the macro's body uses
// twice, inside another such call, is one unknown macro: one R013E at the
// name (an argument expands where it is written), and nothing for the four
// places the expansion copies it to.

macro sq!(x) { x * x }

fn main() -> i32 {
    return sq!(sq!(NOPE!))
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: unknown_bare_macro_nested.k:9:20: error [R013E]: unknown macro 'NOPE!' (macros must be defined or imported before use)
// CHECK-NOT: note
// RUN: { %kairo %s --dump-preprocessed 2>&1 || true; } | %FileCheck %s --check-prefix=PP
// PP: return <unknown_macro> * <unknown_macro> * <unknown_macro> * <unknown_macro>
