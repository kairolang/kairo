// A comparison of two types needs a type on both sides, and one type: a type
// against a value is refused, and so is a pack outside a loop over it.

fn <T> value(x: T) -> i32 {
    // CHECK-DAG: type_compare_reject.k:[[@LINE+1]]:18: error [SC094E]: 'T' is a type, not a value
    eval if x == T {
        return 1
    }

    return 0
}

fn <...T> whole(...args: T) -> i32 {
    // CHECK-DAG: type_compare_reject.k:[[@LINE+1]]:13: error [SC203E]: 'T' is a type pack and stands for several types; it cannot be compared with one type
    eval if T == i32 {
        return 1
    }

    return 0
}

fn <...T> whole_typeof(...args: T) -> bool {
    // CHECK-DAG: type_compare_reject.k:[[@LINE+1]]:19: error [SC203E]: 'T' is a type pack
    return typeof T == i32
}

// The branch a concrete comparison takes is checked, the other one is not.
type Whole = i32

fn taken() -> i32 {
    eval if Whole == bool {
        return "never checked"
    } else {
        // CHECK-DAG: type_compare_reject.k:[[@LINE+1]]:16: error [SC028E]: cannot convert 'string' to 'i32'
        return "checked"
    }
}

fn <T> only_int(x: T) -> i32 requires T == i32 {
    return 1
}

fn main() -> i32 {
    // CHECK-DAG: type_compare_reject.k:[[@LINE+1]]:12: error [SC300E]: 'only_int<bool>' cannot be used: its 'requires' clause does not hold
    return only_int(true) + whole(1, true) + value(1)
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
