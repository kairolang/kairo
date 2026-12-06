// An `eval if` condition made of `true`, `false`, `!`, `&&`, `||` and
// parentheses is decided by the preprocessor for macros: a dead branch
// defines no macro, so a branch and its `else` may each define the same
// macro, and once a condition of an else-if chain is known true no later
// branch defines one. The branches' other text stays for the parser and
// Sema, which drops the dead ones; an unknown macro there is no error.

import std::io::println

eval if true {
    macro A! { 1 }
} else {
    macro A! { 100 }
}

eval if !true || (false && true) {
    macro B! { dead_b!() }
} else if !(false || false) {
    macro B! { 20 }
} else {
    macro B! { dead_else!() }
}

eval if false {
    eval C: i32 = dead_c!()
    macro ONLY! { compile_error!("a dead branch was expanded") }
}

fn body() -> i32 {
    eval if !false && true {
        macro arm! { 300 }
    } else {
        macro arm! { dead_arm!() }
    }

    return arm!
}

fn main() -> i32 {
    println(f"{A!} {B!} {body()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// Every branch reaches the output, the chain after a true condition
// included; no macro body of a dead branch does.
// RUN: %kairo %s --dump-preprocessed | %FileCheck %s --check-prefix=PP --implicit-check-not=dead_
// PP: eval if true {
// PP: } else {
// PP: eval if ! true || ( false && true ) {
// PP: } else if ! ( false || false ) {
// PP: } else {
// PP: eval if false {
// PP-NEXT: eval C : i32 = <unknown_macro>
// PP: eval if ! false && true {
// PP: } else {
// PP: return 300

// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// OUT: 1 20 300
