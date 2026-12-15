// An extension method takes the address of its receiver and an extension
// operator that is not `const self` a reference to it, so neither is called on
// a `@bitfield` field. A `const self` operator, and a method called on a copy,
// are.

enum Mode { Off, On }

struct Bits {
    @bitfield(3) var a:     u32
    @bitfield(2) var m:     Mode
    var              plain: u32
}

extend u32 {
    fn bump(self) {
        self += 1
    }

    fn next(const self) -> u32 {
        return self + 1
    }
}

extend Mode {
    fn op | (self, o: Mode) -> Mode {
        return o
    }

    fn op & (const self, o: Mode) -> Mode {
        return o
    }

    fn op ~ (self) -> Mode {
        return Mode::Off
    }
}

struct Outer { var b: Bits }

fn main() -> i32 {
    var o = Outer()
    var b = Bits()
    b.a.bump()
    (b.a).bump()
    o.b.a.bump()
    var n = b.a.next()
    var x = b.m | Mode::On
    var y = ~b.m
    var z = b.m & Mode::On
    var v = b.a
    v.bump()
    b.a = v.next()
    b.plain.bump()
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: layout_bitfield_receiver.k:43:{{[0-9]+}}: error [SC475E]: 'a' is a '@bitfield' field and has no address
// CHECK: layout_bitfield_receiver.k:44:{{[0-9]+}}: error [SC475E]: 'a' is a '@bitfield' field and has no address
// CHECK: layout_bitfield_receiver.k:45:{{[0-9]+}}: error [SC475E]: 'a' is a '@bitfield' field and has no address
// CHECK: layout_bitfield_receiver.k:46:{{[0-9]+}}: error [SC475E]: 'a' is a '@bitfield' field and has no address
// CHECK: layout_bitfield_receiver.k:47:{{[0-9]+}}: error [SC475E]: 'm' is a '@bitfield' field and has no address
// CHECK: layout_bitfield_receiver.k:48:{{[0-9]+}}: error [SC475E]: 'm' is a '@bitfield' field and has no address
