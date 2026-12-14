// The type of a repeat literal `[x; n]`: n elements of x's type. A constant
// count makes a fixed array and is checked against a fixed target; a
// run-time count makes a runtime array; a vector target takes it as a list.
// A count that differs from a fixed target's length, or is no integer, is an error.
fn count() -> usize { return 3 }

fn main() -> i32 {
    var a = [0u8; 4]
    var ta: bool = a
    var b: [i32; 3] = [7; 3]
    var c: [i32; 2] = [7; 3]
    var d = [1; 2.5]
    var e = [1; count()]
    var f: [i32] = [7; 3]
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: repeat_literal_types.k:9:20: error [SC028E]: cannot convert '[u8; 4]' to 'bool'
// CHECK-DAG: repeat_literal_types.k:11:23: error [SC079E]: array literal has 3 element(s), but '[i32; 2]' needs 2
// CHECK-DAG: repeat_literal_types.k:12:17: error [SC407E]: the count of '[x; n]' must be an integer; this is '{{f64|f32}}'
