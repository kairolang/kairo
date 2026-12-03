// A field of an imported C++ record that is a reference holds an address:
// reading it reads the object it refers to, in a by-value copy of the
// record as well. -finfer-purity calls such a reader pure at most, and a
// function that assigns through the field is neither const nor pure. A
// plain field of the same copy is an input.
//
// `&q.ref` is the address of that object for a local copy `q` too, so a
// `__builtin_copy` into it (an element of a referenced array, a reference
// field of a nested record) writes the caller's memory and the function is
// not pure. Into a plain field of the local copy it writes the function's
// own storage.

ffi "c++" import "inputs/ref_field.hh"

@no_inline fn rd_ref(p: Probe) -> i32 { return p.ref + p.bias }
@no_inline fn rd_plain(p: Probe) -> i32 { return p.bias + 1 }
@no_inline fn wr_ref(p: Probe, v: i32) -> i32 {
    p.ref = v
    return v
}
@no_inline fn cp_ref(p: Probe, v: i32) -> i32 {
    var q = p
    unsafe { __builtin_copy(&q.ref as unsafe *u8, &v as unsafe *const u8, 4) }
    return v
}
@no_inline fn cp_elem(s: Span2, v: i32) -> i32 {
    var q = s
    unsafe { __builtin_copy(&q.arr[1] as unsafe *u8, &v as unsafe *const u8, 4) }
    return v
}
@no_inline fn cp_nested(o: Nest, v: i32) -> i32 {
    var q = o
    unsafe { __builtin_copy(&q.p.ref as unsafe *u8, &v as unsafe *const u8, 4) }
    return v
}
@no_inline fn wr_elem(s: Span2, v: i32) -> i32 {
    s.arr[0] = v
    return v
}
@no_inline fn cp_plain(p: Probe, v: i32) -> i32 {
    var q = p
    unsafe { __builtin_copy(&q.bias as unsafe *u8, &v as unsafe *const u8, 4) }
    return q.bias + v
}

fn main() -> i32 {
    var n: i32 = 1
    var p = probe_of(&n)
    var a = rd_ref(p)
    n = 5
    var b = rd_ref(p)
    if a != 2 || b != 6 { return 1 }

    var c = wr_ref(p, 9)
    if n != 9 || c != 9 { return 2 }
    if rd_plain(p) != 2 { return 3 }

    var d = cp_ref(p, 7)
    if n != 7 || d != 7 { return 4 }

    var xs: [i32; 2] = [1, 2]
    var s = span2_of(&xs)
    var e = cp_elem(s, 8)
    if xs[1] != 8 || e != 8 { return 5 }
    if cp_plain(p, 3) != 6 || n != 7 { return 6 }

    var o = nest_of(&n)
    var f = cp_nested(o, 4)
    if n != 4 || f != 4 { return 7 }

    var g = wr_elem(s, 6)
    if xs[0] != 6 || g != 6 { return 8 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -finfer-purity --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=INF
// INF-DAG: ((pure)) signed int rd_ref(
// INF-DAG: ((const)) signed int rd_plain(
// INF-DAG: ((pure)) signed int cp_plain(

// RUN: { %kairo %s -finfer-purity --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=NEG
// NEG-NOT: ((const)) signed int rd_ref(
// NEG-NOT: (({{const|pure}})) signed int wr_ref(
// NEG-NOT: (({{const|pure}})) signed int cp_ref(
// NEG-NOT: (({{const|pure}})) signed int cp_elem(
// NEG-NOT: (({{const|pure}})) signed int cp_nested(
// NEG-NOT: (({{const|pure}})) signed int wr_elem(

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -finfer-purity -O2 -o %t.exe --cache-dir %t.d/run
// RUN: %t.exe
