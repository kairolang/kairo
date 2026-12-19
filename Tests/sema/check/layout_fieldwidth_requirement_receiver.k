// A method that takes `self` by reference, written as an extension member
// or met through an interface requirement, is not called on a
// `@fieldwidth` field: a bit-field has no address. A `const self` one reads a
// copy of the field. A plain enum's methods are extension members.

interface Bump {
    fn bump(self)
}

interface Peek {
    fn peek(const self) -> u32
}

enum Mode { Off, On }

extend u32 impl Bump, Peek {
    fn bump(self) {
        self += 1
    }

    fn peek(const self) -> u32 {
        return self + 1
    }
}

extend Mode impl Bump {
    fn bump(self) {
        self = Mode::On
    }
}

extend Mode {
    fn is_on(const self) -> bool {
        return self == Mode::On
    }
}

struct Bits {
    @fieldwidth(3) var a: u32
    @fieldwidth(2) var m: Mode
}

fn <T> through(b: *Bits, t: T) -> u32 {
    b->a.bump()
    b->m.bump()
    return b->a.peek()
}

fn main() -> i32 {
    var b = Bits()
    b.a.bump()
    b.m.bump()
    var p = b.a.peek()
    var q = b.m.is_on()
    var r = through(&b, 2)
    var v = b.a
    v.bump()
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: layout_fieldwidth_requirement_receiver.k:44:{{[0-9]+}}: error [SC475E]: 'a' is a '@fieldwidth' field and has no address
// CHECK: layout_fieldwidth_requirement_receiver.k:45:{{[0-9]+}}: error [SC475E]: 'm' is a '@fieldwidth' field and has no address
// CHECK: layout_fieldwidth_requirement_receiver.k:51:{{[0-9]+}}: error [SC475E]: 'a' is a '@fieldwidth' field and has no address
// CHECK: layout_fieldwidth_requirement_receiver.k:52:{{[0-9]+}}: error [SC475E]: 'm' is a '@fieldwidth' field and has no address
