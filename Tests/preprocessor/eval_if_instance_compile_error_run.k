// A generic function whose per-instance `eval if` holds a `compile_error!`
// builds and runs when no instance takes that branch: the branch belongs
// to the instances that take it, and none does here.

import std::io::println

fn <T> narrow(x: T) -> i32 {
    eval if sizeof T > 4 {
        compile_error!("wide instance")
    } else {
        return 2
    }

    return 0
}

fn <T> pick(x: T) -> i32 {
    eval if sizeof T == 1 {
        return 1
    } else if sizeof T == 2 {
        compile_error!("two-byte instance")
    } else {
        return 4
    }

    return 0
}

fn main() -> i32 {
    println(f"{narrow(1 as i8)} {narrow(2 as i32)} {pick(3 as u8)} {pick(4 as i64)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only -A OPT003W 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -A OPT003W -o %t.exe
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// OUT: 2 2 1 4
