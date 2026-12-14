// An array length that is a run-time value makes a runtime array in a
// local's or a parameter's type. A 'const' does too, with a warning and the
// fix-it to 'eval'. A length that does not resolve, a generic value argument
// and a length that is no integer stay errors. Rows of a run-time length
// make the array around them a runtime array too (`h`).
const C = 4
eval E = 2
fn plain(x: usize) -> usize { return x }
class <eval N: usize> Buf { pub var v: i32 }

fn f(n: usize, m: i32, const p: [u8; n]) {
    var a: [u8; E]
    var b: [u8; n]
    var c: [u8; n * 2 + 1]
    var d: [u8; m]
    var e: [u8; C]
    var g: [u8; plain(3)]
    var h: [[u8; n]; 4]
    // a generic value argument and an unresolved length: in
    // runtime_array_classify_unresolved.k (they stop Sema before typing)
    var w: [u8; 3.5]
}

fn later(const p: [u8; k], k: usize) { }

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK-DAG: runtime_array_classify.k:16:17: warning [SC406W]: 'C' is 'const', so '[u8; C]' is a runtime-sized array; write 'eval' for a fixed array
// CHECK-DAG: fix-it:"{{.*}}runtime_array_classify.k":{6:1-6:6}:"eval"
// CHECK-DAG: runtime_array_classify.k:21:17: error [SC407E]: an array length must be an integer; this is '{{f64|f32}}'
// CHECK-DAG: runtime_array_classify.k:24:24: error [SC409E]: the length of 'p' can name only earlier parameters
