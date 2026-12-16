// The right side of `typeof x ==` that is no type stays an expression, as it
// always was: a number, a sum and an undeclared name are refused as before
// (a value where a type is compared, and the name that is not declared).
// Reading a type on that side must not accept any of them.

fn number(x: i32) -> i32 {
    eval if typeof x == 5 {
        return 1
    }

    return 0
}

fn sum(x: i32) -> i32 {
    eval if typeof x == x + 1 {
        return 1
    }

    return 0
}

fn missing(x: i32) -> i32 {
    eval if typeof x == Missing {
        return 1
    }

    return 0
}

fn main() -> i32 {
    return number(1) + sum(1) + missing(1)
}

// --- lit wiring ---

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: error [SC271E]: 'typeof' as a value is a 'TypeInfo'
// CHECK: error [SC271E]: 'typeof' as a value is a 'TypeInfo'
// CHECK: error [SC271E]: 'typeof' as a value is a 'TypeInfo'
// CHECK: error [R020E]: use of undeclared identifier 'Missing'
