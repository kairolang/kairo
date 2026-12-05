// In a file that imports a C or C++ header, a bare `NAME!` no Kairo macro
// table knows is a C macro use, and the preprocessor reports nothing for
// it. Whether a header defines NOPE is Sema's to say, and --syntax-only
// runs no Sema, so nothing is reported there. With Sema, no header defines
// NOPE at all, so it is an unknown macro: the R013E a file with no ffi
// import gets, once.

ffi "c" import "unknown_bare_macro.h"

fn main() -> i32 {
    return NOPE!
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --syntax-only 2>&1 || true; } | %FileCheck %s --allow-empty
// CHECK-NOT: error
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=SEMA --implicit-check-not="error ["
// SEMA: unknown_bare_macro_ffi_syntax_only.k:11:12: error [R013E]: unknown macro 'NOPE!' (macros must be defined or imported before use)
// RUN: { %kairo %s --dump-preprocessed 2>&1 || true; } | %FileCheck %s --check-prefix=PP
// PP: return NOPE!
