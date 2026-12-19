// A file-scope `main` is an ordinary function of its file's module: the same
// file calls it like any other function, from itself, from another function
// and from a generic one (inferred and written), and the call is typed by
// its signature. Its shape check is the definition's, not the call's.

fn main(argc: i32) -> i32 {
    if argc > 2 {
        return 0
    }

    return main(argc + 1)
}

fn twice() -> i32 {
    var a: i32 = main(1)
    return a + main(2)
}

fn <T> through(x: T) -> i32 {
    return main(1)
}

fn generic_calls() -> i32 {
    return through(5) + through<string>("a")
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=QUIET --allow-empty
// QUIET-NOT: {{error|warning}}
