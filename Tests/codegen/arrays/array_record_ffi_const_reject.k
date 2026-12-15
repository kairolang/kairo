// The array behind C's `const int (*)[2]` is const in Kairo too: no write goes
// through the pointer, and only a cast drops the const.

ffi "c" import "array_record_ffi_const.h"

fn main() -> i32 {
    unsafe {
        var unsafe *p = ca_rows()
        (*p)[0] = 3
        var m: unsafe *[i32; 2] = ca_rows()
        var h                   = ca_held()
        (*h.row)[0] = 4
    }

    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: array_record_ffi_const_reject.k:9:{{[0-9]+}}: error [SC071E]
// CHECK-DAG: array_record_ffi_const_reject.k:10:{{[0-9]+}}: error [SC028E]: cannot convert 'unsafe *const [i32; 2]' to 'unsafe *[i32; 2]'
// CHECK-DAG: array_record_ffi_const_reject.k:12:{{[0-9]+}}: error [SC071E]
