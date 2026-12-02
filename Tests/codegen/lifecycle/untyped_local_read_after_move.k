// A local a generic body cannot type that is read again after a by-value
// transfer is not moved there: the transfer copies, and an instance whose
// type cannot be copied is an error at the transfer.

class M {
    pub var v: i32
    pub fn M(self, v: i32) { self.v = v }
    @move
    pub fn M(self, other: Self) = default
}

fn <U> gen(x: U) { var y = x }

fn <T: type> read_after(v: i32) -> i32 {
    var t = T(v)
    gen(t)
    return t.v
}

fn main() -> i32 {
    return read_after<M>(1)
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: { %kairo -fduck-generics %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s
// CHECK: untyped_local_read_after_move.k:16:{{[0-9]+}}: error
