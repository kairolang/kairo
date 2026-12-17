// A fixed array larger than the largest object of the target is an error at
// its length, naming the length, the size of one element and the limit: the
// width of size_t capped at 61 bits, so 2^61 - 1 bytes on a 64-bit target.
// A product that wraps 64 bits is too large like any other, and a
// zero-sized element takes no bytes at any length.

eval fn h(x: usize) -> usize { return x * 0x8000000000000000 }
eval HUGE: usize = 2305843009213693952

struct Empty { }
struct Holder { var a: u8 }

// CHECK: :[[@LINE+1]]:19: error [SC498E]: an array of 2305843009213693952 elements, each at least 1 byte, is larger than the largest object on {{[^,]*}}, 2305843009213693951 bytes
var past_u8: [u8; 2305843009213693952]

// CHECK: :[[@LINE+1]]:21: error [SC498E]: an array of 576460752303423488 elements, each at least 4 bytes, is larger than the largest object on {{[^,]*}}, 2305843009213693951 bytes
var past_i32: [i32; 576460752303423488]

// CHECK: :[[@LINE+1]]:18: error [SC498E]: an array of 18446744073709551615 elements, each at least 8 bytes, is larger than the largest object on {{[^,]*}}, 2305843009213693951 bytes
var wraps: [u64; 18446744073709551615]

// CHECK: :[[@LINE+1]]:30: error [SC498E]: an array of 4294967296 elements, each at least 4294967296 bytes, is larger than the largest object on {{[^,]*}}, 2305843009213693951 bytes
var rows: [[u8; 4294967296]; 4294967296]

// CHECK: :[[@LINE+1]]:22: error [SC498E]: an array of 18446744073709551614 elements, each at least 4 bytes, is larger than the largest object on {{[^,]*}}, 2305843009213693951 bytes
var from_eval: [i32; h(2) - 2]

// CHECK: :[[@LINE+1]]:22: error [SC498E]: an array of 2305843009213693952 elements, each at least 1 byte, is larger than the largest object on {{[^,]*}}, 2305843009213693951 bytes
var from_const: [u8; HUGE]

// a field and a repeat literal are formed through the same check
struct Field {
    var a: u8
// CHECK: :[[@LINE+1]]:17: error [SC498E]: an array of 2305843009213693952 elements, each at least 1 byte, is larger than the largest object on {{[^,]*}}, 2305843009213693951 bytes
    var f: [u8; 2305843009213693952]
}

fn lit() -> i32 {
// CHECK: :[[@LINE+1]]:19: error [SC498E]: an array of 2305843009213693952 elements, each at least 1 byte, is larger than the largest object on {{[^,]*}}, 2305843009213693951 bytes
    var r = [0u8; 2305843009213693952]
    return 0
}

// a sizeof operand and a pointee are array types like any other
fn sized() -> usize {
// CHECK: :[[@LINE+1]]:24: error [SC498E]: an array of 2305843009213693952 elements, each at least 1 byte, is larger than the largest object on {{[^,]*}}, 2305843009213693951 bytes
    return sizeof [u8; 2305843009213693952]
}

// CHECK: :[[@LINE+1]]:19: error [SC498E]: an array of 2305843009213693952 elements, each at least 1 byte, is larger than the largest object on {{[^,]*}}, 2305843009213693951 bytes
fn param(p: *[u8; 2305843009213693952]) { }

// the largest length that fits, and zero-sized elements at any length
var ok_u8: [u8; 2305843009213693951]
var ok_i32: [i32; 576460752303423487]
var ok_rows: [[u8; 4294967296]; 536870911]
var ok_void: [void; 4611686018427387904]
var ok_empty: [Empty; 4611686018427387904]
var ok_zero: [u64; 0]

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
