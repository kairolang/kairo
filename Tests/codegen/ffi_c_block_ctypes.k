// A function an `ffi "c"` block declares with std::ctypes types is declared
// with those C types on every target: labs takes and returns C's `long` and
// llabs C's `long long`, so the block agrees with the C library's own
// declarations. Spelled from the Kairo types it would not: on 64-bit Linux
// i64 is `long` and llabs would be `long llabs(long)`, on Windows labs's
// i32 is `int`, on Darwin labs's i64 is `long long`; each is a conflicting
// declaration of the C function.

import std::ctypes

ffi "c" {
    fn abs(x: ctypes::int) -> ctypes::int
    fn labs(x: ctypes::long) -> ctypes::long
    fn llabs(x: ctypes::longlong) -> ctypes::longlong
}

fn main() -> i32 {
    var a: i64  = abs(-3)
    var l: i64  = labs(-4)
    var ll: i64 = llabs(-5)
    return (a + l + ll) as i32 // exit 12
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: { %kairo %s --print-cxx 2>&1 || true; } | %FileCheck %s --check-prefix=DECL
// DECL-LABEL: CXX PREAMBLE fid {{[0-9]+}}: {{.*}}ffi_c_block_ctypes.k
// DECL-DAG: {{^ *}}extern "C" signed int abs(signed int x);
// DECL-DAG: {{^ *}}extern "C" signed long labs(signed long x);
// DECL-DAG: {{^ *}}extern "C" signed long long llabs(signed long long x);

// RUN: rm -f %t.exe && rm -rf %t.d
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}
// RUN: %t.exe; test $? -eq 12

// Windows (32-bit long) and Darwin (int64_t is `long long`): the object
// compiles, so no declaration conflicts with the target's <stdlib.h>.
// RUN: rm -f %t.win.o %t.mac.o
// RUN: %if sysroot-x86_64-windows-gnu %{ %kairo %s --target=x86_64-w64-windows-gnu -c -o %t.win.o --print-cxx 2>&1 | %FileCheck %s --check-prefix=DECL %}
// RUN: %if sysroot-arm64-macosx %{ %kairo %s --target=arm64-apple-macosx11.0 -c -o %t.mac.o %}
