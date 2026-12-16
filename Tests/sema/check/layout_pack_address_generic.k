// A reference to a field of a generic `@packed` record is refused in the
// instance whose field type needs more than the cap. A generic body that
// names the field by a type parameter has no alignment to compare yet, so it
// is not refused there.

@packed struct <T> G { var a: u8; var v: T }

fn <T> peek(g: *G<T>) -> u8 {
    var *r = &g->v
    return g->a
}

fn main() -> i32 {
    var g = G<u64> { a: 1, v: 2 }
    var *r0 = &g.v
    var h = G<u8> { a: 1, v: 2 }
    var *r1 = &h.v
    return (peek(&g) as i32) + (peek(&h) as i32)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: layout_pack_address_generic.k:15:15: error [SC497E]: 'v' is aligned to 1 in the '@packed' record 'G', but '{{.*}}' needs 8: a reference to it would claim an alignment it does not have
