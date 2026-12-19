// A `main` with no result is called like any function and has no value.

fn main() { }

fn caller() {
    main()
    main()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=QUIET --allow-empty
// QUIET-NOT: {{error|warning}}
