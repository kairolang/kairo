// -finfer-purity never calls a function const (memory(none)) when it reads
// memory its caller can write: through a pointer, safe or raw, a global, a
// record's static field, or a parameter that arrives as a reference (@inout,
// a const record, a const fixed array). Such a function is pure at most.
// Each reader is called twice with one store between the calls; at -O2 a
// const verdict lets clang reuse the first result. A by-value record is a
// copy, an array field in it included, and reading it stays const.

var g: i32 = 7

struct Pt {
    var x: i32
    var y: i32
}

struct Wrap {
    var a: [i32; 3]
}

class Cnt {
    static n: i32 = 0
    var v: i32 = 1
    @no_inline static fn peek(x: i32) -> i32 { return Cnt::n + x }
    @no_inline fn get(self) -> i32 { return self.v }
}

@no_inline fn rd_safe(p: *i32) -> i32 { return *p }
@no_inline fn rd_raw(p: unsafe *i32) -> i32 { return unsafe *p }
@no_inline fn rd_arrow(p: *Pt) -> i32 { return p->x }
@no_inline fn rd_index(p: unsafe *i32) -> i32 { return unsafe p[0] }
@no_inline fn rd_array(const xs: [i32; 3]) -> i32 { return xs[0] + xs[2] }
@no_inline fn rd_array_loop(const xs: [i32; 3]) -> i32 {
    var t: i32 = 0
    for x in xs {
        t += x
    }

    return t
}
@no_inline fn rd_inout(@inout x: i32) -> i32 { return x }
@no_inline fn rd_record(const p: Pt) -> i32 { return p.x }
@no_inline fn rd_global(x: i32) -> i32 { return g + x }
@no_inline fn rd_static(x: i32) -> i32 { return Cnt::n + x }
@no_inline fn by_value(w: Wrap) -> i32 { return w.a[0] + w.a[2] }

fn main() -> i32 {
    var bad: i32 = 0
    var n:   i32 = 1
    var a = rd_safe(&n)
    n = 2
    var b = rd_safe(&n)
    if a != 1 || b != 2 { bad |= 1 }

    var unsafe *raw = unsafe (&n as unsafe *i32)
    a = rd_raw(raw)
    n = 3
    b = rd_raw(raw)
    if a != 2 || b != 3 { bad |= 2 }

    var pt = Pt { x: 1, y: 2 }
    a = rd_arrow(&pt)
    pt.x = 9
    b = rd_arrow(&pt)
    if a != 1 || b != 9 { bad |= 4 }

    a = rd_index(raw)
    n = 4
    b = rd_index(raw)
    if a != 3 || b != 4 { bad |= 8 }

    var xs: [i32; 3] = [1, 2, 3]
    a = rd_array(xs)
    xs[0] = 10
    b = rd_array(xs)
    if a != 4 || b != 13 { bad |= 16 }

    a = rd_array_loop(xs)
    xs[1] = 20
    b = rd_array_loop(xs)
    if a != 15 || b != 33 { bad |= 32 }

    a = rd_inout(&n)
    n = 5
    b = rd_inout(&n)
    if a != 4 || b != 5 { bad |= 64 }

    a = rd_record(pt)
    pt.x = 11
    b = rd_record(pt)
    if a != 9 || b != 11 { bad |= 128 }

    a = rd_global(0)
    g = 8
    b = rd_global(0)
    if a != 7 || b != 8 { bad |= 256 }

    a = rd_static(1)
    Cnt::n = 5
    b = rd_static(1)
    if a != 1 || b != 6 { bad |= 512 }

    a = Cnt::peek(1)
    Cnt::n = 7
    b = Cnt::peek(1)
    if a != 6 || b != 8 { bad |= 1024 }

    var c = Cnt()
    a = c.get()
    c.v = 6
    b = c.get()
    if a != 1 || b != 6 { bad |= 2048 }

    var w = Wrap { a: [1, 2, 3] }
    a = by_value(w)
    w.a[0] = 5
    b = by_value(w)
    if a != 4 || b != 8 { bad |= 4096 }

    if bad != 0 { return 1 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -finfer-purity --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=INF
// INF-DAG: ((pure)) signed int rd_safe(
// INF-DAG: ((pure)) signed int rd_raw(
// INF-DAG: ((pure)) signed int rd_arrow(
// INF-DAG: ((pure)) signed int rd_index(
// INF-DAG: ((pure)) signed int rd_array(
// INF-DAG: ((pure)) signed int rd_array_loop(
// INF-DAG: ((pure)) signed int rd_inout(
// INF-DAG: ((pure)) signed int rd_record(
// INF-DAG: ((pure)) signed int rd_global(
// INF-DAG: ((pure)) signed int rd_static(
// INF-DAG: ((pure)) signed int peek(
// INF-DAG: ((pure)) signed int get(
// INF-DAG: ((const)) signed int by_value(

// RUN: { %kairo %s -finfer-purity --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=NEG
// NEG-NOT: ((const)) signed int {{rd_[a-z_]+|peek|get}}(

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -finfer-purity -O2 -o %t.exe --cache-dir %t.d/run
// RUN: %t.exe
