// A bit-field a C++ header declares has no address either: an extension method
// that takes `self` by reference, `&`, an `@inout` argument and `offsetof` are
// refused (SC475E). A `const self` method reads a copy.

ffi "c++" import "layout_bitfield_imported.hh"

extend i32 {
    fn bump(self) {
        self += 100
    }

    fn seen(const self) -> i32 {
        return self
    }
}

fn add(@inout x: i32) {
    x += 1
}

fn main() -> i32 {
    var f = Flags()
    f.a.bump()
    add(&f.a)
    var n = offsetof Flags.a
    f.plain.bump()
    add(&f.plain)
    // the language copies these receivers: `+` answered by `op +=`, and a
    // field of a temporary
    var sum = f.a + Step { n: 4 }
    Flags().a.bump()
    Outer().inn.a.bump()
    var o = Outer()
    o.inn.a.bump()
    var *p = &f
    p->a.bump()
    f.a += Step { n: 1 }
    var st = f.a as Step
    return f.a.seen() + f.plain + sum
}

struct Step {
    var n: i32
}

extend i32 {
    fn op += (self, o: Step) {
        self += o.n
    }

    fn op as (self) -> Step {
        self += 1
        return Step { n: self }
    }
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -I %S --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: layout_bitfield_imported.k:23:{{[0-9]+}}: error [SC475E]: 'a' is a bit-field and has no address
// CHECK: note [I900N]: copy the field into a variable, or declare 'bump' with 'const self'
// CHECK: layout_bitfield_imported.k:24:{{[0-9]+}}: error [SC475E]: 'a' is a bit-field and has no address
// CHECK: layout_bitfield_imported.k:25:{{[0-9]+}}: error [SC475E]: 'a' is a bit-field and has no address
// CHECK: layout_bitfield_imported.k:34:{{[0-9]+}}: error [SC475E]: 'a' is a bit-field and has no address
// CHECK: layout_bitfield_imported.k:36:{{[0-9]+}}: error [SC475E]: 'a' is a bit-field and has no address
// CHECK: layout_bitfield_imported.k:37:{{[0-9]+}}: error [SC475E]: 'a' is a bit-field and has no address
// CHECK-NEXT: note [I900N]: copy the field into a variable, use 'op +=' on it, and store it back
// CHECK: layout_bitfield_imported.k:38:{{[0-9]+}}: error [SC475E]: 'a' is a bit-field and has no address
// CHECK-NEXT: note [I900N]: copy the field into a variable, or declare 'op as' with 'const self'
