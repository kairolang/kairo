// In a file that imports a C or C++ header, a bare `NAME!` no Kairo macro
// table knows is a C macro use, never R013E. Whether the header defines
// NOPE is Sema's to say, and --syntax-only runs no Sema, so nothing is
// reported here. The error comes from Sema in a full compile.

ffi "c" import "unknown_bare_macro.h"

fn main() -> i32 {
    return NOPE!
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --syntax-only 2>&1 || true; } | %FileCheck %s --allow-empty
// CHECK-NOT: error
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=SEMA --allow-empty
// SEMA-NOT: R013E
// RUN: { %kairo %s --dump-preprocessed 2>&1 || true; } | %FileCheck %s --check-prefix=PP
// PP: return NOPE!
