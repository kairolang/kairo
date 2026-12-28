// Braces in a generic body name a field that the specialization serving the
// instance does not have and its base does. The base's field is not the
// record's own to initialize: an error at the use, never a value given to
// another field.

class <T> B { pub var k: i32 = 4 }
class <T> B<*T> { pub var q: *i32; pub var k: i32 = 4 }

class <T> G { pub var k: i32 = 0; pub var z: i32 = 1 }
class <T> G<*T> derives B<T> { pub var z: i32 = 2; pub var w: i32 = 3 }

// a base that is another instance of the record itself
class <T> S { pub var k: i32 = 0 }
class <T> S<*T> derives S<T> { pub var z: i32 = 2 }

fn <T> make(t: T) -> i32 {
    var g = G<T> { k: 7 }
    return g.z
}

fn <T> self_based(t: T) -> i32 {
    var s = S<T> { k: 7 }
    return s.k
}

fn main() -> i32 {
    var x: i32 = 5
    var n      = make(1) + make(&x)
    return n + self_based(1) + self_based(&x)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: error
// CHECK: k:28:28: error [SC040E]: 'G<*i32>' has no field named 'k'
// CHECK: k:17:{{[0-9]+}}: note {{.*}}: the braces are written here
// CHECK: k:10:{{[0-9]+}}: note {{.*}}: 'G<*i32>' is declared here
// CHECK-NOT: error
// CHECK: k:29:32: error [SC040E]: 'S<*i32>' has no field named 'k'
// CHECK-NOT: error
