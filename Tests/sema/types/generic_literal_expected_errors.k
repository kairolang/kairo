// What a literal's expected type does not decide. A typed argument keeps the
// type it has (Box(x) with x: i32 is a Box<i32>, whatever is expected), a float
// literal is never taken by an integer type, and an integer too big for the
// expected type is reported as the literal at a plain variable is, not as a
// conversion between two instances.

class <T> Box {
    pub var v: T
    pub fn Box(self, v: T) { self.v = v }
}

fn <T> mk(x: T) -> Box<T> { return Box<T>(x) }
fn take_u8(b: Box<u8>) -> u8 { return b.v }

fn main() -> i32 {
    var x: i32 = 5
    var bs: [Box<u8>]
    var typed_ctor: Box<i64> = Box(x)
    var typed_call: Box<i64> = mk(x)
    var plain:      u8       = 300
    var big_ctor:   Box<u8>  = Box(300)
    var big_call:   Box<u8>  = mk(300)
    var big_arg                = take_u8(Box(301))
    bs.push(Box(302))
    var flt_ctor:   Box<i64> = Box(6.5)
    var flt_call:   Box<i64> = mk(6.5)
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } > %t.out
// RUN: %FileCheck %s --input-file=%t.out --implicit-check-not="error [SC063E]"
// CHECK-DAG: generic_literal_expected_errors.k:18:32: error [SC028E]: cannot convert 'Box<i32>' to 'Box<i64>'
// CHECK-DAG: generic_literal_expected_errors.k:19:32: error [SC028E]: cannot convert 'Box<i32>' to 'Box<i64>'
// CHECK-DAG: generic_literal_expected_errors.k:20:32: error [SC075E]: literal '300' does not fit in 'u8'
// CHECK-DAG: generic_literal_expected_errors.k:21:36: error [SC075E]: literal '300' does not fit in 'u8'
// CHECK-DAG: generic_literal_expected_errors.k:22:35: error [SC075E]: literal '300' does not fit in 'u8'
// CHECK-DAG: generic_literal_expected_errors.k:23:46: error [SC075E]: literal '301' does not fit in 'u8'
// CHECK-DAG: generic_literal_expected_errors.k:24:17: error [SC075E]: literal '302' does not fit in 'u8'
// CHECK-DAG: generic_literal_expected_errors.k:25:32: error [SC028E]: cannot convert 'Box<f64>' to 'Box<i64>'
// CHECK-DAG: generic_literal_expected_errors.k:26:32: error [SC028E]: cannot convert 'Box<f64>' to 'Box<i64>'
