// A record instance a generic body names only through a constructor call
// whose local has an inferred type (`var c = Cell<T>(v)`) gets its hop note
// at that call, as it does when the local's type is written out. The error
// itself stays at the root's use. An instance the rules accept (`Cell<i32>`)
// is not reported.
class Mv {
    pub var id: i32
    pub fn Mv(self, id: i32) { self.id = id; }
    @move fn Mv(self, other: Self) { self.id = other.id; }
}

class <T> Cell {
    pub var v: T
    fn Cell(self, v: T) { self.v = v; }
    @copy fn Cell(self, const other: Self) = default
}

fn <T> wrap(v: T) -> i32 {
    var c = Cell<T>(v)
    return 1
}

fn main() -> i32 { return wrap(Mv(3)) + wrap(4); }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="in instantiation of"
// CHECK: instance_hop_inferred_local.k:23:27: error [SC129E]: 'Cell<Mv>' cannot have a defaulted copy constructor: field 'v' of type 'Mv' is move-only
// CHECK-NEXT: instance_hop_inferred_local.k:13:9: note [SC129N]: 'v' declared here
// CHECK-NEXT: instance_hop_inferred_local.k:15:11: note [I900N]: the defaulted copy constructor is declared here
// CHECK-NEXT: instance_hop_inferred_local.k:19:{{[0-9]+}}: note [I900N]: in instantiation of 'Cell<Mv>' required here
