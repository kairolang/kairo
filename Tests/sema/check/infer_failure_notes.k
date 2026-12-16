fn <T> make() -> [T] { return [] }
fn <T, U> half(x: T) -> U? = null
fn <T> pick(a: T, b: T) -> T = b
fn <T> both(v: [T], n: i32, x: T) -> i32 = n

fn main() -> i32 {
    var a: i32 = 1
    var b: i64 = 2
    var m = make()
    var h = half(a)
    var p = pick(a, b)
    var v: [u8] = [1]
    var q = both(v, 3, b)
    return 0
}

// --- lit wiring ---
// An inference that fails says which parameter it is about: the one nothing deduced, the one
// an earlier argument already decided and which argument that was.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: infer_failure_notes.k:1:1: note [I900N]: candidate not viable: could not deduce every generic parameter from the arguments; 'T' is not deduced, write it, 'make<...>'
// CHECK-DAG: infer_failure_notes.k:2:1: note [I900N]: candidate not viable: could not deduce every generic parameter from the arguments; 'U' is not deduced, write it, 'half<...>'
// CHECK-DAG: infer_failure_notes.k:3:1: note [I900N]: candidate not viable: cannot convert argument of type 'i64' to parameter 'b' of type 'T'; 'T' is already 'i32', from the argument of 'a'
// CHECK-DAG: infer_failure_notes.k:4:1: note [I900N]: candidate not viable: cannot convert argument of type 'i64' to parameter 'x' of type 'T'; 'T' is already 'u8', from the argument of 'v'
