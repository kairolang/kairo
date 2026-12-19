// A `main` inside a `module` block is `m::main`: this file has no entry of
// its own, so it links beside a file that has one.

module m {
    pub fn main() -> i32 {
        return 5
    }
}

pub fn five() -> i32 {
    return m::main()
}

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S && { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=QUIET --allow-empty
// QUIET-NOT: {{error|warning}}
