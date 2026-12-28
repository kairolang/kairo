// A bit-field reached through a C++ reference member is one of an object that
// outlives the call, also when a temporary holds the reference: a method that
// takes `self` by reference is refused (SC475E), as it is on a variable. A field
// of the temporary itself is copied for the call, and `const self` reads one

ffi "c++" import "layout_bitfield_ref_member.hh"

extend i32 {
    fn next(self) {
        self += 1
    }

    fn seen(const self) -> i32 {
        return self
    }
}

fn main() -> i32 {
    var v = view()
    v.r.a.next()
    view().r.a.next()
    moved().r.a.next()
    view().r.plain.next()
    view().v.a.next()
    return view().r.a.seen() + view().cr.a.seen()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: layout_bitfield_ref_member.k:20:{{[0-9]+}}: error [SC475E]
// CHECK: layout_bitfield_ref_member.k:21:{{[0-9]+}}: error [SC475E]
// CHECK: layout_bitfield_ref_member.k:22:{{[0-9]+}}: error [SC475E]
