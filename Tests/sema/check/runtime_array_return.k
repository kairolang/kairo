// A runtime array is not returned, like a fixed one (SC044E), rather than
// rejected for a length that is no constant.
fn make(n: usize) -> [i32; n] {
    loop { }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: runtime_array_return.k:3:1: error [SC044E]: 'make' returns an array; an array is not returned by value, return '[T]' or fill an '@inout' parameter
