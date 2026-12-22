// A constructor of a generic record that leaves a field of type `T` to its
// default is accepted at the pattern, and judged at each instance: where
// nothing builds the argument type, SC173E at the use that made the instance.
// An instance whose argument has a default is clean, as is one whose
// `requires` removes the constructor.

class Owned {
    pub var n: i32
    pub fn Owned(self, n: i32) {
        self.n = n
    }

    @move pub fn Owned(self, other: Self) = default
}

class <T> Leaves {
    pub var v: T
    pub fn Leaves(self) { }
}

class <T> Late {
    pub var v: T
    pub fn Late(self, x: T) {
        self.log()
        self.v = x
    }

    fn log(self) { }
}

class <T> Built {
    pub var v: T
    pub fn Built(self, x: T) {
        self.v = x
    }
}

class <T> Gated {
    pub var v: T
    pub fn Gated(self) requires sizeof T == 1 { }
    pub fn Gated(self, x: T) {
        self.v = x
    }
}

fn main() -> i32 {
    var a = Leaves<Owned>()
    var b = Late<Owned>(Owned(1))
    var c = Built<Owned>(Owned(2))
    var d = Leaves<i32>()
    var e = Late<i32>(3)
    var f = Gated<Owned>(Owned(4))
    var g = Leaves<bool>()
    var h = Leaves<*i32>()
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: generic_ctor_dependent_field_unset.k:47:{{[0-9]+}}: error [SC173E]: constructor of 'Leaves<{{.*}}Owned>' does not initialize field 'v', and 'Owned' has no default constructor
// CHECK-DAG: generic_ctor_dependent_field_unset.k:48:{{[0-9]+}}: error [SC173E]: field 'v' is not initialized on every path through the constructor of 'Late<{{.*}}Owned>', and 'Owned' has no default constructor
