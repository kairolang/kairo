// A union whose first field is a record with only argument constructors
// still has a default: zero bytes, no constructor run. It reads 0 through
// the record's field and through the f32, and a union built by naming a
// field is unchanged. The union is dirtied first so zero is not luck.

import std::io::println

struct P {
    var x: i32

    fn P(self, x: i32) {
        self.x = x
    }
}

union U {
    var p: P
    var f: f32
}

@no_inline
fn dirty() -> i32 {
    var buf: [u8; 64]
    for var i: usize = 0; i < 64; ++i {
        buf[i] = 0xFF
    }

    return buf[17] as i32
}

@no_inline
fn zero() -> U {
    var u: U
    return u
}

fn main() -> i32 {
    var d = dirty()
    var u = zero()
    println(f"p {u.p.x} f {u.f} d {d}")

    var named = U { f: 1.5 }
    println(f"named {named.f}")
    return u.p.x
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: { %t.exe; echo "exit $?"; } | %FileCheck %s --match-full-lines
// CHECK: p 0 f 0 d 255
// CHECK-NEXT: named 1.5
// CHECK-NEXT: exit 0
