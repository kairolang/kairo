// An FFI function with a pointer to an array, parameter or result, named as
// a `fn` value: the value calls the C function `int (*)[2]` declares, and a
// C caller can be handed the function itself.

ffi "c" import "array_record_ffi_fnvalue.h"

ffi "c" fn arv_sum(p: unsafe *[i32; 2]) -> i32

ffi "c" fn arv_pick(p: unsafe *[i32; 2]) -> unsafe *[i32; 2] {
    return p
}

fn main() -> i32 {
    var a: [i32; 2] = [1, 2]
    var f           = arv_sum
    var g           = arv_pick
    unsafe {
        var unsafe *q = g(unsafe &a)
        return f(unsafe &a) + arv_call(arv_sum) + (*q)[1] // 3 + 11 + 2
    }
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s %S/array_record_ffi_fnvalue.c -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 16
