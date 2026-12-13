// An instance of a generic is refused where it moves its T, at a
// NON_TRANSFER argument: a local of a generic function filled from another
// local, and a method of a generic record that returns its field by value.
// SC051E at the use, a note at the generic naming where the move is.
// non_transfer_generic_accepts.k has the instances that never move the T:
// behind a pointer or a const parameter, or built in place.

class Pin {
    pub var n: i32 = 0
    fn Pin(self) { }
    @copy
    fn Pin(self, const other: Self) = delete
    @move
    fn Pin(self, other: Self) = delete
}

fn <T> local_t(p: *T) -> i32 {
    var t: T = T()
    var u    = t
    return 0
}

class <T> Holder {
    pub var v: T = T()
    fn get(self) -> T {
        return self.v
    }
}

fn use_local() -> i32 {
    var pin = Pin()
    return local_t(&pin)
}

fn use_method() -> i32 {
    var h = Holder<Pin>()
    return h.v.n
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: non_transfer_generic_holds.k:32:{{[0-9]+}}: error [SC051E]: in 'local_t<Pin>', cannot move a value of type 'Pin': its move constructor is deleted
// CHECK-DAG: non_transfer_generic_holds.k:17:8: note [I900N]: every type parameter may be moved, and 'local_t' moves a 'Pin' into variable 'u'
// CHECK-DAG: non_transfer_generic_holds.k:36:{{[0-9]+}}: error [SC051E]: in 'Holder<Pin>', cannot move a value of type 'Pin': its move constructor is deleted
// CHECK-DAG: non_transfer_generic_holds.k:23:{{[0-9]+}}: note [I900N]: every type parameter may be moved, and 'Holder' takes or returns a 'Pin' by value
