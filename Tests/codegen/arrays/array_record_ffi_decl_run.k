// An FFI function Kairo declares with a pointer to an array, as a parameter
// or the result, is the C function a header declares with `int (*)[2]`:
// one function, whether Kairo declares it without a body (defined in C) or
// defines it (called from the header's inline function), and Kairo's calls
// pass and get back the same address.

ffi "c" import "array_record_ffi_decl.h"

ffi "c" fn ard_first(p: unsafe *[i32; 2]) -> i32

ffi "c" fn ard_sum(p: unsafe *[i32; 2]) -> i32 {
    var s = 0
    unsafe {
        for var e in *p {
            s += e
        }
    }

    return s
}

ffi "c" fn ard_pick(p: unsafe *[i32; 2]) -> unsafe *[i32; 2] {
    return p
}

fn main() -> i32 {
    var a: [i32; 2] = [7, 8]
    unsafe {
        var unsafe *q = ard_pick(unsafe &a)
        return ard_first(unsafe &a) + ard_call() + (*q)[1] // 7 + (11 + 6) + 8
    }
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s %S/array_record_ffi_decl.c -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 32
