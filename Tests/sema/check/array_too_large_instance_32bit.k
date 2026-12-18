// The limit at an instance follows the target: 2^32 - 1 bytes on a 32-bit one.

fn <T> mk(x: T) -> usize {
// CHECK: :[[@LINE+1]]:{{[0-9]+}}: error [SC498E]: in '{{[^']*}}': an array of 1073741824 elements, each at least 4 bytes, is larger than the largest object on {{[^,]*}}, 4294967295 bytes
    var r = [x; 1073741824]
    return 0
}

fn main() -> i32 {
    mk(5i32)
    mk(5u8)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --target i686-linux-gnu 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
