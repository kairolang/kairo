// A `compile_error!`, `compile_warn!` or `compile_note!` in an `eval if`
// branch that is not taken reports nothing, whatever decides the
// condition: a literal, an `eval` constant, a `defined!` only Sema can
// answer, or a type fact, at file scope, in a class body and in a function
// body, in an else branch, down an else-if chain and from inside a macro.

import std::io::println

struct Q { var a: u8; var b: i64; var c: u8 }

macro guard!() { compile_error!("from a macro") }

eval if sizeof Q == 10 { compile_error!("q10") }

eval if 1 == 2 { compile_error!("literal") }

eval WIDE: bool = false
eval if WIDE { compile_warn!("eval constant") }

eval if defined!(__KAIRO_TEST_NO_SUCH_MACRO__) || 1 == 2 { compile_error!("open") }

eval if sizeof Q == 16 {
    eval QS: i32 = 24
} else {
    eval QS: i32 = 0
    compile_error!("else of a taken sizeof")
}

eval if alignof Q == 1 {
    compile_error!("first link")
} else if sizeof Q == 16 {
    eval R: i32 = 2
} else {
    eval R: i32 = 0
    compile_warn!("last link")
}

// A dead outer branch takes a decided inner one with it; a kept outer
// branch keeps only the inner branch that is taken.
eval if sizeof Q == 8 {
    eval if 1 < 2 { compile_error!("inner of a dead outer") }
}

eval if sizeof Q == 16 {
    eval if 2 < 1 { compile_error!("dead inner of a kept outer") }
}

eval if sizeof Q == 10 { guard!() }

class Box {
    var x: i32 = 3
    eval if sizeof Q == 10 { compile_note!("class body") }
}

fn body() -> i32 {
    eval if sizeof Q == 10 { compile_error!("function body") }
    eval if sizeof Q != 16 {
        compile_warn!("function body warning")
    } else {
        return 4
    }

    return 0
}

fn main() -> i32 {
    var b = Box()
    println(f"{QS} {R} {b.x} {body()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only -A OPT003W 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning|note}}

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -A OPT003W -o %t.exe
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// OUT: 24 2 3 4
