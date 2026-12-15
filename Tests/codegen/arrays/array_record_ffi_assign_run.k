// A pointer-to-array parameter of an FFI function is written inside its body:
// another parameter, a local, an array's address, a C struct's field or null
// goes into it. Into an `@inout` one the write reaches the caller's pointer.

ffi "c" import "array_record_ffi_assign.h"

import std::io

ffi "c" fn ara_last(p: unsafe *[i32; 2], q: unsafe *[i32; 2]) -> i32 {
    p = q
    unsafe {
        return (*p)[1]
    }
}

ffi "c" fn ara_walk(p: unsafe *[i32; 2], c: unsafe *ara_cell) -> i32 {
    var b: [i32; 2] = [10, 20]
    unsafe {
        var unsafe *was = p
        p = c->p
        var s = (*p)[0]
        p = unsafe &b
        s += (*p)[1]
        p = was
        s += (*p)[0]
        p = &null
        return if (p == &null) => (s) else => 0
    }
}

ffi "c" fn ara_set(@inout p: unsafe *[i32; 2], q: unsafe *[i32; 2]) {
    p = q
}

fn main() -> i32 {
    var a: [i32; 2] = [1, 2]
    var b: [i32; 2] = [7, 8]
    unsafe {
        var        c  = ara_cell { p: unsafe &b }
        var unsafe *r = unsafe &a
        ara_set(&r, unsafe &b)
        io::println(
            f"{ara_last(unsafe &a, unsafe &b)} {ara_call()} {ara_walk(unsafe &a, unsafe &c)} {(*r)[0]} {r == unsafe &b}",
        )
    }

    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 8 6 28 7 true
