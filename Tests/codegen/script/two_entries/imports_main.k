// A command-line input that imports a file with a `main` of its own: the
// imported `main` is a function, not a second entry.

import lib

fn main() -> i32 {
    return lib::main() - 3
}

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S && { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=QUIET --allow-empty
// QUIET-NOT: {{error|warning}}
