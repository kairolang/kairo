// An initializer's fields run in the order written, whatever order the
// record stores them in (structures.mdx): `S` is stored b, a, c, and its
// initializer written a, b, c still calls the three functions in that
// order, as one written in any other order does. Nested initializers and
// an initializer in a call or a return are ordered the same way.

var ticks: u64 = 0

fn t64() -> u64 {
    ticks += 1
    return ticks
}

fn t8() -> u8 {
    return t64() as u8
}

struct S { var a: u8; var b: u64; var c: u8 }

struct Inner { var x: u64; var y: u8 }
struct Outer { var a: u8; var i: Inner; var b: u8 }

fn make() -> S {
    return S { a: t8(), b: t64(), c: t8() }
}

fn sum(s: S) -> u64 {
    return (s.a as u64) * 100 + s.b * 10 + (s.c as u64)
}

fn main() -> i32 {
    if sizeof S != 16 { return 1 }
    if sizeof Outer != 24 { return 2 }

    var s = S { a: t8(), b: t64(), c: t8() }
    if (s.a != 1) || (s.b != 2) || (s.c != 3) { return 10 }

    var r = S { c: t8(), b: t64(), a: t8() }
    if (r.c != 4) || (r.b != 5) || (r.a != 6) { return 11 }

    var m = S { b: t64(), a: t8(), c: t8() }
    if (m.b != 7) || (m.a != 8) || (m.c != 9) { return 12 }

    var o = Outer { a: t8(), i: Inner { x: t64(), y: t8() }, b: t8() }
    if (o.a != 10) || (o.i.x != 11) || (o.i.y != 12) || (o.b != 13) { return 13 }

    var f = make()
    if (f.a != 14) || (f.b != 15) || (f.c != 16) { return 14 }

    if sum(S { a: t8(), b: t64(), c: t8() }) != 1700 + 180 + 19 { return 15 }

    // One field with an effect, the others constant.
    var one = S { a: 1, b: t64(), c: 2 }
    if (one.a != 1) || (one.b != 20) || (one.c != 2) { return 16 }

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
