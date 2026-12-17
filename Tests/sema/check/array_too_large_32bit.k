// The limit follows the target: on a 32-bit target no object takes more than
// 2^32 - 1 bytes, and usize is four bytes, so lengths that fit a 64-bit
// target are errors here.

// CHECK: :[[@LINE+1]]:19: error [SC498E]: an array of 4294967296 elements, each at least 1 byte, is larger than the largest object on {{[^,]*}}, 4294967295 bytes
var past_u8: [u8; 4294967296]

// CHECK: :[[@LINE+1]]:21: error [SC498E]: an array of 1073741824 elements, each at least 4 bytes, is larger than the largest object on {{[^,]*}}, 4294967295 bytes
var past_u32: [u32; 1073741824]

// CHECK: :[[@LINE+1]]:25: error [SC498E]: an array of 1073741824 elements, each at least 4 bytes, is larger than the largest object on {{[^,]*}}, 4294967295 bytes
var past_usize: [usize; 1073741824]

// CHECK: :[[@LINE+1]]:29: error [SC498E]: an array of 65537 elements, each at least 65536 bytes, is larger than the largest object on {{[^,]*}}, 4294967295 bytes
var big_rows: [[u8; 65536]; 65537]

var ok_u8: [u8; 4294967295]
var ok_u32: [u32; 1073741823]
var ok_usize: [usize; 1073741823]
var ok_rows: [[u8; 65536]; 65535]

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --target i686-linux-gnu 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
