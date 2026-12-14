// `as void` converts a zero-sized value only, and only in that direction.
// A sized value, `void` to a zero-sized type, a zero-sized local
// initializer and a zero-sized default stay refused; the cast itself is
// accepted (OK), and so is a nullable read proven non-null.

struct Marker { }

fn <T> pass(x: T) -> T {
    return x
}

fn ok() -> void {
    var m = Marker {}
    m as void
    var v: void = pass(m) as void
    var a: [Marker; 2]
    var w: void = a as void
    var q: Marker? = Marker {}
    var x: void = q as void
}

eval if defined!(BAD) {
    fn bad() -> void {
        var n = 3 as void
        var k = () as Marker
        var p: void = Marker {}
    }

    fn maybe(q: Marker?) -> void {
        var r = q as void
    }

    fn dflt(a: void = Marker {}) { }
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --check-prefix=OK
// RUN: { %kairo %s --type-check-only -DBAD 2>&1 || true; } | %FileCheck %s --check-prefix=BAD
// OK-NOT: error
// BAD-DAG: void_cast.k:24:17: error [SC027E]: no conversion from 'i32' to 'void'
// BAD-DAG: void_cast.k:25:17: error [SC027E]: no conversion from 'void' to 'Marker'
// BAD-DAG: void_cast.k:26:23: error [SC028E]: cannot convert 'Marker' to 'void'
// BAD-DAG: void_cast.k:30:17: error [SC027E]: no conversion from 'Marker?' to 'void'
// BAD-DAG: void_cast.k:33:23: error [SC028E]:
