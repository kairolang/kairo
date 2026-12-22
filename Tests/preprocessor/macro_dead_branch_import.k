// A macro import in an `eval if` branch decided false binds nothing, in each
// written form: a use outside the branch expands the macro of the live
// import, and with no live import the name is unknown (R013E).

import std::io::println

eval if true {
    import lib_a::named!
    import lib_a::{braced!}
    import lib_a::*
} else {
    import lib_b::named!
    import lib_b::{braced!}
    import lib_b::*
}

fn main() -> i32 {
    println(f"{named!()} {braced!()} {wild!()}")
    return 0
}

// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S/inputs/macro_dead_branch_import -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 1 2 3
// RUN: { %kairo %S/inputs/macro_dead_branch_import/only_dead.k -I %S/inputs/macro_dead_branch_import --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=ONLY
// ONLY: only_dead.k:6:{{[0-9]+}}: error [R013E]
