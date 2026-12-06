// Defaults keep the order they are declared in when the fields are
// stored in another one. A default may read the fields declared before it
// (structures.mdx), so no field moves across a field whose default runs
// code: `m` below still finds `n` built, and the defaults that run code
// still run in declared order. The fields between such defaults are
// stored in the order that leaves the least padding.

var ticks: i32 = 0

fn tick() -> i32 {
    ticks += 1
    return ticks
}

// As declared: n 0, big 8, m 16, tail 24: 32 bytes.
// Stored: big 0, n 8, m 9, tail 16: 24 bytes.
struct Reads {
    var n:    u8  = 1
    var big:  u64 = 7
    var m:    u8  = n + 1
    var tail: u64 = 9
}

// As declared: a 0, w 8, x 16, c 20, z 24, y 32: 40 bytes.
// Stored: w 0, a 8, x 12, z 16, c 24, y 28: 32 bytes.
struct Runs {
    var a: u8  = 1
    var w: u64 = 5
    var x: i32 = tick()
    var c: u8  = 3
    var z: u64 = 6
    var y: i32 = tick()
}

fn main() -> i32 {
    if sizeof Reads != 24 { return 1 }
    if sizeof Runs != 32 { return 2 }

    var r = Reads {}
    if (r.n != 1) || (r.big != 7) || (r.m != 2) || (r.tail != 9) { return 10 }
    var *pr = &r
    if ((&r.big as usize) - (pr as usize)) != 0 { return 11 }
    if ((&r.n as usize) - (pr as usize)) != 8 { return 12 }
    if ((&r.m as usize) - (pr as usize)) != 9 { return 13 }
    if ((&r.tail as usize) - (pr as usize)) != 16 { return 14 }

    // The default reads the value the initializer gave.
    var q = Reads { n: 5 }
    if (q.n != 5) || (q.m != 6) { return 15 }
    var k = Reads { tail: 3, n: 8 }
    if (k.n != 8) || (k.m != 9) || (k.tail != 3) || (k.big != 7) { return 16 }

    // x's default runs before y's.
    var u = Runs {}
    if (u.x != 1) || (u.y != 2) { return 20 }
    if (u.a != 1) || (u.w != 5) || (u.c != 3) || (u.z != 6) { return 21 }
    var v = Runs { z: 60, a: 10 }
    if (v.x != 3) || (v.y != 4) || (v.z != 60) || (v.a != 10) { return 22 }
    var *pu = &u
    if ((&u.w as usize) - (pu as usize)) != 0 { return 23 }
    if ((&u.x as usize) - (pu as usize)) != 12 { return 24 }
    if ((&u.y as usize) - (pu as usize)) != 28 { return 25 }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
