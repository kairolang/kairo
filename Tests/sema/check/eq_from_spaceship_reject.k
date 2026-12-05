// An `op <=>` meets an `op ==` requirement only where `a == b` is derived
// from it with the requirement's shape: a declared `op ==` of another shape
// is the type's own and wins, and a `<=>` that writes its receiver cannot
// meet a requirement on a `const self`.

class Other {
    pub var v: i32
    pub fn Other(self, v: i32) {
        self.v = v
    }

    pub fn op == (const self, const o: i32) -> bool = self.v == o

    pub fn op <=> (const self, const o: Other) -> Ordering {
        return Ordering::Equal
    }
}

class Writes {
    pub var v: i32
    pub fn Writes(self, v: i32) {
        self.v = v
    }

    pub fn op <=> (self, const o: Writes) -> Ordering {
        return Ordering::Equal
    }
}

class Declared impl Eq {
    pub var v: i32
    pub fn Declared(self, v: i32) {
        self.v = v
    }

    pub fn op <=> (self, const o: Declared) -> Ordering {
        return Ordering::Equal
    }
}

fn <T impl Eq> same(a: T, b: T) -> bool {
    return a == b
}

fn main() {
    var a = same(Other(1), Other(1))
    var b = same(Writes(1), Writes(1))
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: eq_from_spaceship_reject.k:30:21: error [SC162E]: 'Declared' declares 'impl Eq' but does not conform to it: it has no 'op ==' with the requirement's signature
// CHECK-DAG: eq_from_spaceship_reject.k:46:13: error [SC162E]: 'Other' does not conform to 'Eq': no member 'op ==' with the requirement's signature
// CHECK-DAG: eq_from_spaceship_reject.k:47:13: error [SC162E]: 'Writes' does not conform to 'Eq': no member 'op ==' with the requirement's signature
