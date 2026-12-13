// A class that declares no constructor and derives a base whose own fields
// may stay unset (a `bool`, a safe pointer, a record of those, the
// argument of a generic base) takes those fields as its own: building it
// is no error at the class, and delayed initialization follows each such
// field of a local to its first read. A read before a store is SC179E at
// the read; a store first, or no read at all, is accepted.

class Box { pub var on: bool  pub var n: i32 = 0 }
class <T> GBox { pub var v: T }
class Kid derives Box { pub var w: i32 = 1 }
class GKid derives GBox<bool> { }
class Grand derives Kid { }

fn set_first() -> bool {
    var k = Kid()
    k.on = true
    return k.on
}

fn never_read() -> i32 {
    var k: Kid
    var g = GKid()
    return k.w + k.n
}

fn generic_set() -> bool {
    var g: GKid
    g.v = false
    return g.v
}

fn read_first() -> bool {
    var k = Kid()
    return k.on
}

fn generic_read() -> bool {
    var g: GKid
    return g.v
}

fn grand_read() -> bool {
    var g = Grand()
    return g.on
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: delayed_init_unset_base_field.k:34:12: error [SC179E]: 'k.on' is used before it is set
// CHECK: delayed_init_unset_base_field.k:39:12: error [SC179E]: 'g.v' is used before it is set
// CHECK: delayed_init_unset_base_field.k:44:12: error [SC179E]: 'g.on' is used before it is set
