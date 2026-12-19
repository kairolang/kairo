// A `main` that is not `pub` is private to its file like any function:
// calling it from the importer is the usual access error, with the
// `pub` fix-it.

import hidden

fn main() -> i32 {
    return hidden::main()
}

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S && { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
// DIAG:      app_hidden.k:8:18: error [SC242E]: 'main' is private to its file
// DIAG-NEXT: fix-it:{{.*}}hidden.k{{.*}}:"pub "
// DIAG-NEXT: hidden.k:3:4: note [SC242N]: 'main' is private by default: a declaration with no visibility keyword is 'priv' when its file has no module.k above it
