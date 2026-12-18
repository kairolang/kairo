// A C function a header declares with no exception specification is nounwind,
// and its Kairo definition terminates, so `@unwind` on it is an error and
// `@no_unwind` agrees. `@unwind` and `@no_unwind` are both fine on an
// `ffi "c"` function no header declares.

ffi "c++" import "unwind_ffi_c.h"

@unwind ffi "c" fn c_bare(x: i32) -> i32 {
    return x
}

@no_unwind ffi "c" fn c_bare2(x: i32) -> i32 {
    return x
}

@unwind fn lib::c_ns(x: i32) -> i32 = x
@no_unwind fn lib::c_ns2(x: i32) -> i32 = x

@unwind ffi "c" fn c_free(x: i32) -> i32 {
    return x
}

@no_unwind ffi "c" fn c_free2(x: i32) -> i32 {
    return x
}

fn main() -> i32 = 0

// --- lit wiring -----------------------------------------------------------
// RUN: not %kairo %s --type-check-only 2>&1 | %FileCheck %s --implicit-check-not="error ["
// CHECK: unwind_ffi_c.k:8:1: error [SC267E]: '@unwind' contradicts the header's declaration of 'c_bare', which has C linkage and no exception specification, so it is nounwind
// CHECK: unwind_ffi_c.k:16:1: error [SC267E]: '@unwind' contradicts the header's declaration of 'c_ns', which has C linkage and no exception specification, so it is nounwind
