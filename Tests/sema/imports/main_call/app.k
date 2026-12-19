// `main` obeys the import boundary like any function: a `pub fn main` of
// an imported file is called as `foo::main()`, and the importer's own
// `main` is a different function that `main()` still names.

import foo

fn main() -> i32 {
    var call_main = foo::main(1)
    return call_main + helper()
}

fn helper() -> i32 {
    return foo::main(2) + main()
}

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S && { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=QUIET --allow-empty
// QUIET-NOT: {{error|warning}}
