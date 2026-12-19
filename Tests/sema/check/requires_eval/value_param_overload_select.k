// Overloads told apart only by a `requires` over a value parameter: the
// clause that is false at the call's arguments makes its candidate not
// viable, so the call picks the other one and is not ambiguous.

fn <T, eval N: i32> pick(const x: T) -> i32 requires N > 2 {
    return 1
}

fn <T, eval N: i32> pick(const x: T) -> i32 requires N <= 2 {
    return 2
}

fn <eval N: usize> len(const a: [i32; N]) -> i32 requires N > 2 {
    return 10
}

fn <eval N: usize> len(const a: [i32; N]) -> i32 requires N <= 2 {
    return 20
}

fn <eval N: usize> only(const a: [i32; N]) -> i32 requires N > 2 {
    return 30
}

fn <eval N: usize> only(const a: [i32; N]) -> i32 requires N > 8 {
    return 40
}

fn main() -> i32 {
    var a: [i32; 2] = [1, 2]
    var b: [i32; 4] = [1, 2, 3, 4]
    var x           = pick<i32, 1>(5) + pick<i32, 3>(5)
    var y           = len(a) + len(b)
    var z           = only(b)
    return x + y + z
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --allow-empty
