// A fixed array's `fill` and `to_vec` are its slice view's, and their
// `requires T impl Copyable` is checked at the element type: a primitive
// element meets it through its copy constructor, whatever its width, on
// the array itself, through a pointer to it and on a subslice of it. An
// element that is not COPY is SC153E on the array as on the slice.

import std::io

pub class M {
    pub var n: i32 = 4

    fn M(self) { }

    @move fn M(self, other: M) {
        self.n = other.n
    }
}

fn main() -> i32 {
    var b: [u8; 4]
    b.fill(7)
    var h: [u16; 3]
    h.fill(700)
    var c: [i8; 2]
    c.fill(-3)
    var w: [u32; 2]
    w.fill(70000)
    io::println(f"u8 {b[0]} {b[3]} u16 {h[2]} i8 {c[1]} u32 {w[0]}")

    var *p = &b
    p->fill(9)
    b[1..3].fill(5)
    var v = b.to_vec()
    io::println(f"ptr {b[0]} {b[1]} {b[2]} {b[3]} vec {v.size()} {v[1]}")

    eval if defined!(BAD) {
        var m: [M; 2]
        m.fill(M())
        var ms: [M;] = m
        ms.fill(M())
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      u8 7 7 u16 700 i8 -3 u32 70000
// CHECK-NEXT: ptr 9 5 5 9 vec 4 5
// RUN: { %kairo %s --type-check-only -DBAD 2>&1 || true; } | %FileCheck %s --check-prefix=BAD
// BAD: fixed_array_fill_copyable_run.k:38:9: error [SC153E]: 'fill' cannot be called on '[M;]': its 'requires' clause does not hold
// BAD-NEXT: slice.k:{{[0-9]+}}:{{[0-9]+}}: note [SC153N]: 'M' does not conform to 'Copyable'
// BAD: fixed_array_fill_copyable_run.k:40:9: error [SC153E]: 'fill' cannot be called on '[M;]': its 'requires' clause does not hold
