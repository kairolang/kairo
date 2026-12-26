// A field whose type can be neither copied nor moved is built where it
// stands, in the order of the declaration that serves the instance. In a
// generic body (`F<T> { .. }`) that may be the primary or a partial
// specialization. When every declaration puts the in-place fields in the
// order written, the initializer runs its fields as written in every
// instance: a field written before them runs first, and they run after it
// in that shared order. The same initializer at a concrete type is the
// control.
//
// `seq` records the order the field values run in: each call appends its
// digit.

import std::io::println

var seq: i32 = 0

fn step(d: i32) -> i32 {
    seq = seq * 10 + d
    return seq
}

class Pin {
    pub var v: i32 = 0
    fn Pin(self) { }
    fn Pin(self, v: i32) { self.v = v }
    @copy fn Pin(self, const other: Self) = delete
    @move fn Pin(self, other: Self) = delete
}

struct <T> F { var a: i32; var p: Pin; var b: i32; var t: T }
struct <T> F<*T> { var p: Pin; var b: i32; var a: i32; var t: *T? }

fn <T> build(t: T) -> i32 {
    var f = F<T> { a: step(1), p: Pin(step(2)), b: step(3), t: t }
    return f.b
}

fn main() -> i32 {
    var x: i32 = 5

    seq = 0
    build(7)
    println(f"primary {seq}")

    seq = 0
    build(&x)
    println(f"partial {seq}")

    seq = 0
    var c = F<*i32> { a: step(1), p: Pin(step(2)), b: step(3), t: &x }
    println(f"concrete {seq} {c.a} {c.p.v} {c.b}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=ICE --allow-empty
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
// ICE-NOT: internal compiler error
// ICE-NOT: error
// OUT: primary 123
// OUT-NEXT: partial 123
// OUT-NEXT: concrete 123 1 12 123
