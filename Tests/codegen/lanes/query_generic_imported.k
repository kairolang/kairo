// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
//
// The lane queries over a type parameter answer as Sema does for the
// concrete type, in a file that names no lane type: false for
// `i32` and for imported C vectors that are none of the 42 types (3 lanes,
// 64 bits, an under-aligned typedef).

ffi "c++" import "query_generic_imported.hh"
import std::io

fn <T> isv() -> bool {
    return __builtin_simd_is_vector<T>()
}

fn <T> ism() -> bool {
    return __builtin_simd_is_mask<T>()
}

fn main() -> i32 {
    io::println(f"i32 {isv<i32>()} {ism<i32>()} {__builtin_simd_is_vector<i32>()}")
    io::println(f"f3 {isv<qgi_f3>()} {ism<qgi_f3>()} {__builtin_simd_is_vector<qgi_f3>()}")
    io::println(f"f2 {isv<qgi_f2>()} {ism<qgi_f2>()} {__builtin_simd_is_vector<qgi_f2>()}")
    io::println(f"u2 {isv<qgi_u2>()} {ism<qgi_u2>()} {__builtin_simd_is_vector<qgi_u2>()}")
    return 0
}

// --- lit wiring ---
// CHECK: i32 false false false
// CHECK: f3 false false false
// CHECK: f2 false false false
// CHECK: u2 false false false
