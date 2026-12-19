// Where the types the candidates ask for do not leave exactly one the call
// can be, the call is typed with nothing expected, as it always was: a typed
// value decides its own type and is no match, and a literal that fits two
// candidates picks neither: the call is ambiguous (SC064E).

class <T> Box {
    pub var v: T
    pub fn Box(self, v: T) { self.v = v }
}

fn <T> mk(x: T) -> Box<T> { return Box<T>(x) }

fn which(b: Box<i64>) -> i32 { return 1 }
fn which(b: Box<f64>) -> i32 { return 2 }
fn pk(b: Box<u8>) -> i32 { return 3 }
fn pk(b: Box<i64>) -> i32 { return 4 }

fn main() -> i32 {
    var x: i32 = 5
    var typed_ctor = which(Box(x))
    var typed_call = which(mk(x))
    var both_ctor = pk(Box(7))
    var both_call = pk(mk(7))
    var int_float = which(Box(7))
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } > %t.out
// RUN: %FileCheck %s --input-file=%t.out --implicit-check-not="error [SC028E]"
// CHECK-DAG: generic_literal_expected_alt_errors.k:20:22: error [SC063E]: no matching overload for call to 'which'
// CHECK-DAG: generic_literal_expected_alt_errors.k:21:22: error [SC063E]: no matching overload for call to 'which'
// CHECK-DAG: generic_literal_expected_alt_errors.k:22:21: error [SC064E]: call to 'pk' is ambiguous: more than one candidate matches at the same rank
// CHECK-DAG: generic_literal_expected_alt_errors.k:23:21: error [SC064E]: call to 'pk' is ambiguous: more than one candidate matches at the same rank
// CHECK-DAG: generic_literal_expected_alt_errors.k:24:21: error [SC064E]: call to 'which' is ambiguous: more than one candidate matches at the same rank
