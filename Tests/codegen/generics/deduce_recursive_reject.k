// A self-recursive call deduces the parameters its arguments name and no
// others: U appears in no parameter of rec, so the call is still SC063E.

fn <T, U> rec(x: T, n: i32) {
    if n > 0 {
        rec(x, n - 1)
    }
}

fn <T> count(n: i32) {
    if n > 0 {
        count(n - 1)
    }
}

fn main() -> i32 {
    rec<i32, i64>(1, 2)
    count<i32>(2)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: deduce_recursive_reject.k:6:9: error [SC063E]: no matching overload for call to 'rec'
// CHECK: could not deduce every generic parameter from the arguments
// CHECK: deduce_recursive_reject.k:12:9: error [SC063E]: no matching overload for call to 'count'
// CHECK: could not deduce every generic parameter from the arguments
