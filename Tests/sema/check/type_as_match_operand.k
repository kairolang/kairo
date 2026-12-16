// A type or a module where a `match`, a `for` or a `return` reads a value,
// and as a whole statement: each is reported once, in type checking.

import std::io

class Own {
    pub var a: i32 = 3
}

enum E { A, B }

fn <T> gen(x: T) -> i32 {
    match T { // T
        case _ { return 1 }
    }

    return 0
}

fn nothing() {
    return Own // ret
}

fn <U> over(x: U) -> i32 {
    return 0
}

fn generic_fn() {
    return over // fn
}

fn main() -> i32 {
    match Own { } // stmt
    match E { // enum
        case .A { return 1 }
        case _ { return 2 }
    }

    match std::io { // module
        case _ { return 1 }
    }

    var v = match Own { case _ => 1 } // expr
    for x in Own { // for
        std::println(f"{x}")
    }

    for x in E { // for enum
        std::println("e")
    }

    // Values: nothing to report.
    match Own() {
        case _ { }
    }

    for i in 0..2 { }
    Own // bare
    return gen(v)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: type_as_match_operand.k:13:11: error [SC094E]: 'T' is a type, not a value
// CHECK-DAG: type_as_match_operand.k:21:12: error [SC094E]: 'Own' is a type, not a value
// CHECK-DAG: type_as_match_operand.k:29:12: error [SC094E]: 'over' is a generic function
// CHECK-DAG: type_as_match_operand.k:33:11: error [SC094E]: 'Own' is a type, not a value
// CHECK-DAG: type_as_match_operand.k:34:11: error [SC094E]: 'E' is a type, not a value
// CHECK-DAG: type_as_match_operand.k:39:11: error [SC094E]: 'std::io' is a module, not a value
// CHECK-DAG: type_as_match_operand.k:43:19: error [SC094E]: 'Own' is a type, not a value
// CHECK-DAG: type_as_match_operand.k:44:14: error [SC094E]: 'Own' is a type, not a value
// CHECK-DAG: type_as_match_operand.k:48:14: error [SC094E]: 'E' is a type, not a value
// CHECK-DAG: type_as_match_operand.k:58:5: error [SC094E]: 'Own' is a type, not a value
