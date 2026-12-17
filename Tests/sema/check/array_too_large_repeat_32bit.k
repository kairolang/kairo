// The limit of a repeat count follows the target: no object takes more than
// 2^32 - 1 bytes on a 32-bit target.

fn past() -> i32 {
// CHECK: :[[@LINE+1]]:19: error [SC498E]: an array of 4294967296 elements, each at least 1 byte, is larger than the largest object on {{[^,]*}}, 4294967295 bytes
    var r = [0u8; 4294967296]
    return 0
}

fn fits() -> i32 {
    var r = [0u8; 4294967295]
    return 0
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --target i686-linux-gnu 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
