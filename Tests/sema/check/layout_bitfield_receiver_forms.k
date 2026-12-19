// An extension method takes its receiver by reference, so a @fieldwidth field
// has none to give: SC475E wherever the receiver is reached from (a method's
// self, an array element, a pointer, a generic record's instance). A copy of
// the field, a field with no @fieldwidth and a const self operator are fine.

enum Mode { Off, On }

extend u32 {
    fn bump(self) {
        self += 1
    }
}

extend Mode {
    fn flip(self) {
        self = Mode::On
    }

    fn op & (const self, o: Mode) -> Mode {
        return o
    }
}

class Bits {
    @fieldwidth(3) var a:     u32
    @fieldwidth(2) var m:     Mode
    var              plain: u32

    fn from_self(self) {
        self.a.bump()
        self.plain.bump()
    }
}

struct <T> Gen {
    @fieldwidth(3) var a: u32
    var              n: u32
}

extend <T> Gen<T> {
    fn from_ext(self) {
        self.a.bump()
        self.n.bump()
    }
}

fn main() -> i32 {
    var arr = [Bits(), Bits()]
    arr[0].a.bump()
    arr[0].plain.bump()
    var *pb = &arr[1]
    (*pb).a.bump()
    pb->m.flip()
    var g = Gen<u8>()
    g.a.bump()
    g.n.bump()
    var v = arr[0].a
    v.bump()
    var x = arr[0].m & Mode::On
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: layout_bitfield_receiver_forms.k:30:13: error [SC475E]: 'a' is a '@fieldwidth' field and has no address
// CHECK: layout_bitfield_receiver_forms.k:42:13: error [SC475E]: 'a' is a '@fieldwidth' field and has no address
// CHECK: layout_bitfield_receiver_forms.k:49:11: error [SC475E]: 'a' is a '@fieldwidth' field and has no address
// CHECK: layout_bitfield_receiver_forms.k:52:10: error [SC475E]: 'a' is a '@fieldwidth' field and has no address
// CHECK: layout_bitfield_receiver_forms.k:53:7: error [SC475E]: 'm' is a '@fieldwidth' field and has no address
// CHECK: layout_bitfield_receiver_forms.k:55:6: error [SC475E]: 'a' is a '@fieldwidth' field and has no address
