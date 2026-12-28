// A runtime-array parameter of an `ffi "c"` function is the pointer alone, as C
// declares it: a parameter after the array gets its value, a header's
// declaration of the same function agrees, a C caller of a Kairo definition
// passes a pointer, and the body reads the length its extent gives. Arguments
// are evaluated once, in the order written. An `ffi "c++"` function (xsum)
// takes the view, as a Kairo one does.

ffi "c" import "runtime_array_ffi_abi.h"

import std::io

ffi "c" fn csum(n: usize, const a: [i32; n], k: i32) -> i32
ffi "c" fn cfill(n: usize, @inout a: [i32; n])

ffi "c" fn kfirst(n: usize, const a: [i32; n], k: i32) -> i32 {
    var s = 0
    for v in a {
        s += v
    }

    return s * 100 + k + a.size() as i32
}

ffi "c" fn kdouble(n: usize, @inout a: [i32; n]) {
    for var i: usize = 0; i < a.size(); ++i {
        a[i] *= 2
    }
}

ffi "c" fn khalf(n: usize, const a: [i32; n * 2], k: i32) -> i32 {
    return a[n] + k
}

ffi "c++" fn xsum(n: usize, const a: [i32; n], k: i32) -> i32 {
    var s = 0
    for v in a {
        s += v
    }

    return s * 10 + k
}

@no_inline
fn len(n: usize) -> usize {
    io::println(f"len {n}")
    return n
}

@no_inline
fn after() -> i32 {
    io::println("after")
    return 8
}

var gf: [i32; 3] = [4, 5, 6]
var g:  i32      = csum(3, gf, 1)

fn main() -> i32 {
    var m              = len(3)
    var a:    [i32; m] = [1; m]
    var fixed          = [1, 2, 3]
    io::println(f"c {csum(m, a, 7)}")
    io::println(f"c fixed {csum(3, fixed, 7)}")
    var r = csum(len(3), a, after())
    io::println(f"c ordered {r}")
    cfill(m, &a)
    io::println(f"filled {a[0]} {a[2]}")
    kdouble(m, &a)
    io::println(f"kairo {kfirst(m, a, 7)}")
    var d           = m * 2
    var w: [i32; d] = [9; d]
    io::println(f"half {khalf(m, w, 1)}")
    io::println(f"c++ {xsum(m, a, 7)}")
    io::println(f"global {g}")
    io::println(f"from c {c_calls_kairo()}")
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s %S/runtime_array_ffi_abi.c -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK:      len 3
// CHECK-NEXT: c 3007
// CHECK-NEXT: c fixed 6007
// CHECK-NEXT: len 3
// CHECK-NEXT: after
// CHECK-NEXT: c ordered 3008
// CHECK-NEXT: filled 0 2
// CHECK-NEXT: kairo 610
// CHECK-NEXT: half 10
// CHECK-NEXT: c++ 67
// CHECK-NEXT: global 15001
// CHECK-NEXT: from c 9084
