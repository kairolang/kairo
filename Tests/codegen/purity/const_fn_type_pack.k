// A type pack's elements are a const function's inputs, and they arrive as
// references to the caller's objects. Reading one reads memory the caller
// may change between two calls, so a const function that takes a type pack
// promises the backend what a @pure one does: its two calls around a store
// are not merged at -O2. A caller that hands the pack its own by-value
// parameters reads nothing of its own caller's and keeps the stronger
// promise.

fn add2(a: i32, b: i32) const -> i32 { return a + b }

@no_inline fn <...T> fwd(...args: T) const -> i32 { return add2(args...) }
@no_inline fn caller(a: i32, b: i32) const -> i32 { return fwd(a, b) }

fn main() -> i32 {
    var x: i32 = 1
    var y: i32 = 2
    var a = fwd(x, y)
    x = 10
    var b = fwd(x, y)
    if a != 3 || b != 12 { return 1 }

    a = caller(x, y)
    y = 20
    b = caller(x, y)
    if a != 12 || b != 30 { return 2 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -finfer-purity --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=CXX
// CXX-DAG: ((pure)) signed int fwd(T && ... args)
// CXX-DAG: ((const)) signed int caller(signed int a, signed int b)

// RUN: { %kairo %s -finfer-purity --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=NEG
// NEG-NOT: ((const)) signed int fwd(

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe --cache-dir %t.d/run
// RUN: %t.exe
