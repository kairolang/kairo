// `main` inside a `module m { }` block is `m::main`, an ordinary function:
// `main()` in the block names it, `m::main()` names it from outside, and the
// file's own `main` is a different function.

module m {
    fn main(count: usize) -> string {
        return ""
    }

    fn inside() -> string {
        return main(1)
    }
}

fn main() -> i32 {
    var s: string = m::main(2)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=QUIET --allow-empty
// QUIET-NOT: {{error|warning}}
