// The checks of a runtime-shaped class reach across its base: a base's
// length field stays frozen in a derived object (SC071E); a derived
// field's length names only earlier fields of its own class, since a bare
// name never reaches a base's member (R020E); a derived constructor's shape
// clause gives every length field of the object, the base's included
// (SC459E otherwise); a constructor with no clause cannot be called (SC458E);
// a derived class is held by value nowhere a base cannot be (SC412E).
class Base {
    var n: u32
    var b: [u8; n]
}

class Derived derives Base {
    var m: u16
    var c: [u8; m]

    fn Derived(self, a: u32, k: u16) shape { n: a, m: k } { }
    fn Derived(self, k: u8) shape { m: 1 } { }
    fn Derived(self, k: i64) { }

    fn grow(self) {
        self.n += 1
        self.c[0] = 2
    }
}

class Plain { var len: u32 }
class NamesBase derives Plain { var d: [u8; len] }

fn frz(p: *Derived) {
    p->n = 3
}

fn by_value(d: Derived) { }

fn main() -> i32 {
    var d = Derived(3 as i64)
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: runtime_shape_derive_checks.k:8:7: error [SC116E]: the runtime-shaped type 'Base' (trailing, 1 runtime field) is not yet supported
// CHECK-DAG: runtime_shape_derive_checks.k:13:7: error [SC116E]: the runtime-shaped type 'Derived' (computed, 2 runtime fields) is not yet supported
// CHECK-DAG: runtime_shape_derive_checks.k:18:29: error [SC459E]: the shape clause must give each length field once: 'n' is missing
// CHECK-DAG: runtime_shape_derive_checks.k:22:9: error [SC071E]: 'n' sizes 'b'; it cannot change after the object is built
// CHECK-DAG: runtime_shape_derive_checks.k:28:45: error [R020E]: use of undeclared identifier 'len'
// CHECK-DAG: runtime_shape_derive_checks.k:31:5: error [SC071E]: 'n' sizes 'b'; it cannot change after the object is built
// CHECK-DAG: runtime_shape_derive_checks.k:34:16: error [SC412E]: 'Derived' has a run-time size and cannot be a by-value parameter; hold it through a pointer or in a vector '[Derived]'
// CHECK-DAG: runtime_shape_derive_checks.k:37:13: error [SC458E]: 'Derived' has a runtime-sized field; this constructor needs a shape clause giving 'n' and 'm'
