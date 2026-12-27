// A mistake in the branch of an `eval if` that compares types is reported as an
// error of the program, at the expression, and ends the compile: no header is
// written, and the `match` behind the mistake is not reached

import std::io::println

fn two(a: i32, b: i32) -> i32 { return a + b }

pub fn <T> count(x: T) -> i32 {
    eval if T == i32 {
        // CHECK: :[[@LINE+1]]:{{[0-9]+}}: error [SC001E]: this expression does not type-check
        const n = two(x, 1)
        match n {
            case 1 { return 2 }
            default { return 3 }
        }
    } else {
        return 0
    }
}

fn main() -> i32 {
    println(f"{count(1)} {count(true)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: { %kairo %s -o %t.d/a.exe 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="nternal"
// RUN: not %kairo %s -o %t.d/a.exe
// RUN: test ! -e %t.d/a.exe
// RUN: { %kairo %s --type-check-only --emit-headers %t.d/h 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="nternal"
// RUN: not %kairo %s --type-check-only --emit-headers %t.d/h
// RUN: test ! -e %t.d/h/type_compare_branch_error.hh
