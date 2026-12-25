// The cast down from a mixin may be in a file that neither the mixin nor the
// object knows: the object is held to it once both are in the program.
import self::mixin::K
import self::object::{
    Q,
    read,
}

fn <X derives K<X>> down(k: *K<X>) -> *X {
    return k as *X
}

fn main() -> i32 {
    var q = Q()
    return down<Q>(&q)->q + read()
}

// --- lit wiring -----------------------------------------------------------

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: object.k:6:9: error [SC001E]: variable 'k' holds a 'K<Q>' by value, and no 'Q' contains this 'K<Q>'
// CHECK-NEXT: app.k:10:12: note [I900N]: '*K<X>' is cast to '*X' here, which takes every 'K<Q>' for part of a 'Q'
