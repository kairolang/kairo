// `x in c` calls `c`'s `op in`, so `c` is its `self`: one that takes `self` by
// reference is not called on a `@fieldwidth` field, nor on a field of a packed
// record that is aligned below its type. A `const self` one of an extension
// reads a copy.

struct Bits {
    @fieldwidth(3) var a: u32
    @fieldwidth(3) var b: u16
}

extend u32 {
    fn op in (self, x: u32) -> bool {
        self += 1
        return self == x
    }
}

extend u16 {
    fn op in (const self, x: u32) -> bool {
        return self as u32 == x
    }
}

struct Set4 {
    var a: i32

    fn op in (self, x: i32) -> bool {
        return x == self.a
    }
}

@pack(1)
struct Packed {
    var c: u8
    var s: Set4
}

fn main() -> i32 {
    var s   = Bits()
    var p   = Packed { c: 1, s: Set4 { a: 2 } }
    var one = 3 in s.a
    var two = 3 in s.b
    var ok  = 2 in p.s
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: layout_bitfield_in_receiver.k:41:{{[0-9]+}}: error [SC475E]: 'a' is a '@fieldwidth' field and has no address
// CHECK: layout_bitfield_in_receiver.k:43:{{[0-9]+}}: error [SC497E]:
