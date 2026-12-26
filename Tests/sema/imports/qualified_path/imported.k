// No R079W in a file that imports the module, whatever the import's form. An
// import of another module, or one in a branch that is not taken, is none.

eval if defined!(PLAIN) {
    import std::io
} else if defined!(SELECTIVE) {
    import std::io::{println}
} else if defined!(SINGLE) {
    import std::io::println
} else if defined!(ALIAS) {
    import std::io as out
} else if defined!(GLOB) {
    import std::io::*
} else if defined!(BRACE) {
    import std::{io}
} else if defined!(PARENT_GLOB) {
    import std::*
} else {
    import std::utility
}

fn main() -> i32 {
    std::io::println("a")
    std::io::println("b")
    std::io::println("c")
    std::io::println("d")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only -D PLAIN 2>&1 | %FileCheck %s --check-prefix=OK --allow-empty
// RUN: %kairo %s --type-check-only -D SELECTIVE 2>&1 | %FileCheck %s --check-prefix=OK --allow-empty
// RUN: %kairo %s --type-check-only -D SINGLE 2>&1 | %FileCheck %s --check-prefix=OK --allow-empty
// RUN: %kairo %s --type-check-only -D ALIAS 2>&1 | %FileCheck %s --check-prefix=OK --allow-empty
// RUN: %kairo %s --type-check-only -D GLOB 2>&1 | %FileCheck %s --check-prefix=OK --allow-empty
// RUN: %kairo %s --type-check-only -D BRACE 2>&1 | %FileCheck %s --check-prefix=OK --allow-empty
// RUN: %kairo %s --type-check-only -D PARENT_GLOB 2>&1 | %FileCheck %s --check-prefix=OK --allow-empty
// RUN: %kairo %s --type-check-only 2>&1 | %FileCheck %s --check-prefix=WARN
// OK-NOT: R079
// WARN: imported.k:{{[0-9]+}}:5: warning [R079W]: 'std::io' is named by its full path 4 times
