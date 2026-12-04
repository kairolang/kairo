// `==` / `!=` between two nullables compare them as one type only when one
// inner converts to the other. Pointers to unrelated classes do not, and
// neither do an `i32` and a `bool`: each pair is an error, in either
// operand order.

class B { pub var a: i32 = 0 }
class A { pub var a: i32 = 0 }

fn unrelated(x: *A?, y: *B?) -> bool {
    return x == y
}

fn unrelated_ne(x: *B?, y: *A?) -> bool {
    return x != y
}

fn widths(x: i32?, y: bool?) -> bool {
    return x == y
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: related_compare_reject.k:10:12: error [SC066E]: no operator '==' for operands '*A?' and '*B?'
// CHECK: related_compare_reject.k:14:12: error [SC066E]: no operator '!=' for operands '*B?' and '*A?'
// CHECK: related_compare_reject.k:18:12: error [SC066E]: no operator '==' for operands 'i32?' and 'bool?'
