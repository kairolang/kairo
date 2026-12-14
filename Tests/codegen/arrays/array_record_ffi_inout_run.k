// An `@inout` pointer-to-array parameter of an FFI function is the
// `int (*&)[2]` a header declares: one function, and the call reads and writes
// through the caller's pointer.

ffi "c" import "array_record_ffi_inout.h"

ffi "c" fn ari_set(@inout p: unsafe *[i32; 2], q: unsafe *[i32; 2]) {
    unsafe {
        (*p)[0] = (*q)[1]
    }
}

fn main() -> i32 {
    var a: [i32; 2] = [4, 5]
    var b: [i32; 2] = [6, 7]
    unsafe {
        var unsafe *q = unsafe &a
        ari_set(&q, unsafe &b)
        return (*q)[0] // 7
    }
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 7
