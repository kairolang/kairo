// A `compile_error!`, `compile_warn!` or `compile_note!` in a taken `eval if`
// branch is reported, once: a type fact, a literal, an else branch, a
// `defined!` only Sema answers; at file scope, in a class body, in a
// function body and from inside a macro.

struct Q { var a: u8; var b: i64; var c: u8 }

macro guard!() { compile_error!("from a macro") }

eval if sizeof Q == 16 { compile_error!("taken sizeof") }

eval if 1 == 2 {
    eval A: i32 = 1
} else {
    compile_warn!("taken else")
}

eval if sizeof Q == 16 { guard!() }

class Box {
    var x: i32 = 3
    eval if alignof Q == 8 { compile_note!("class body") }
}

fn body() -> i32 {
    eval if sizeof Q == 16 { compile_error!("function body") }
    return 0
}

eval if !defined!(__KAIRO_TEST_NO_SUCH_MACRO__) { compile_warn!("open kept") }

fn main() -> i32 { return body() }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only -A OPT003W 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK-DAG: eval_if_taken_compile_error.k:10:26: error [R010E]: "taken sizeof"
// CHECK-DAG: eval_if_taken_compile_error.k:15:5: warning [R010W]: "taken else"
// CHECK-DAG: eval_if_taken_compile_error.k:18:26: error [R010E]: "from a macro"
// CHECK-DAG: eval_if_taken_compile_error.k:8:18: note [I900N]: diagnostic emitted from this macro body
// CHECK-DAG: eval_if_taken_compile_error.k:22:30: note [R010N]: "class body"
// CHECK-DAG: eval_if_taken_compile_error.k:26:30: error [R010E]: "function body"
// CHECK-DAG: eval_if_taken_compile_error.k:30:51: warning [R010W]: "open kept"
// RUN: { %kairo %s --type-check-only -A OPT003W 2>&1 || true; } | grep -c "\[R010" | %FileCheck %s --check-prefix=COUNT
// COUNT: 6
