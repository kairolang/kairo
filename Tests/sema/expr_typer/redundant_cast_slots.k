// A cast that gives a literal its type, selects an overload or fixes a
// deduced parameter is not redundant (SC031W): each shape below is clean, and
// the widening into a slot that already takes the source type still warns.
// The generic is bounded, so nothing but the lint is under test.

fn f(x: u32) -> i32 { return 1 }
fn f(x: u64) -> i32 { return 2 }

fn <T impl Ord> max2(a: T, b: T) -> T { if a > b { return a } return b }

fn take_i64(x: i64) { }

fn literal_into_var() -> usize {
    var n = 0 as usize
    return n
}

fn literal_operand_of_shift() -> u64 {
    return (1 as u64) << 63
}

fn narrowed_literal_chain() -> u32 {
    return -6 as i32 as u32
}

fn overloaded_callee(x: u32) -> i32 {
    return f(x as u64)
}

fn deduced_parameter(a: u64, b: u32) -> u64 {
    return max2(a, b as u64)
}

fn widening_into_a_fitting_slot(s: i16) {
    take_i64(s as i64)
}

fn main() -> i32 { return 0 }

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=SC031W --implicit-check-not=error
// CHECK: redundant_cast_slots.k:[[@LINE-7]]:14: warning [SC031W]: redundant cast: 'i16' converts to 'i64' implicitly
