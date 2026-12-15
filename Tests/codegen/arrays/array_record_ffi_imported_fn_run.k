// An imported C function with a pointer to an array, parameter or result, named
// as a `fn` value: held in a variable, passed to a Kairo function, kept in a
// list and in a nullable. C handed the function itself sees its own address.

ffi "c" import "array_record_ffi_imported_fn.h"

import std::io

ffi "c" fn own_diff(p: unsafe *[i32; 2]) -> i32 {
    return (*p)[1] - (*p)[0]
}

fn <T> same(x: T) -> T {
    return x
}

fn run(f: fn(unsafe *[i32; 2]) -> i32, p: unsafe *[i32; 2]) -> i32 {
    return f(p)
}

fn maybe(on: bool) -> (fn(unsafe *[i32; 2]) -> i32)? {
    if on {
        return arm_sum
    }

    return null
}

fn main() -> i32 {
    var a:  [i32; 2]                      = [7, 8]
    var w:  [u64; 2]                      = [1, 9]
    var f                                 = arm_sum
    var g                                 = arm_pick
    var h                                 = arm_wide
    var fs: [fn(unsafe *[i32; 2]) -> i32]
    fs.push(arm_sum)
    unsafe {
        var unsafe *own  = g(unsafe &a, 1)
        var unsafe *back = g(unsafe &a, 0)
        io::println(
            f"{f(unsafe &a)} {run(arm_sum, own)} {(*own)[0]} {back == unsafe &a} {h(unsafe &w)} {fs[0](back)}",
        )

        var m? = maybe(true)
        if m? {
            io::println(f"maybe {m(own)}")
        }
    }

    // a generic parameter: C's function and one with a body here
    fs.push(own_diff)
    var s = same(arm_sum)
    unsafe {
        io::println(f"generic {fs[1](unsafe &a)} {s(unsafe &a)}")
    }

    io::println(f"back {arm_call(arm_sum)} {arm_is_sum(arm_sum)}")
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s %S/array_record_ffi_imported_fn.c -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      15 7 3 true 9 15
// CHECK-NEXT: maybe 7
// CHECK-NEXT: generic 1 15
// CHECK-NEXT: back 7 1
