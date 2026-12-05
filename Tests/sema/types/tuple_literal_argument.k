// A tuple literal argument with an element that has no type of its own
// (`null`, `&null`, an untyped number, a list literal) takes the
// parameter's tuple element by element, as it does as an initializer
// (primitives.mdx §5: a parameter is an expected type).

fn f(t: (i32?, i32)) { }
fn w(t: (u8, i64)) { }
fn n(t: ((i32?, i32), i32)) { }
fn p(t: (*i32?, i32)) { }
fn l(t: ([u8], i32)) { }
fn v(t: [(i32?, i32)]) { }
fn k(t: (i32?, i32)) { }
fn k(t: (i32, i32)) { }

class C {
    fn C(self, t: (i32?, i32)) { }
    fn m(self, t: (i32?, i32)) { }
}

fn <T> d(t: (T?, i32), x: T) { }
fn amb(t: (i32?, i32)) { }
fn amb(t: (i64?, i32)) { }
fn <T> g(t: (T?, i32)) { }
fn exact(t: (i32, i32)) { }

fn main() {
    f((null, 2))
    w((1, 2))
    n(((null, 1), 2))
    p((&null, 1))
    l(([1, 2], 2))
    v([(null, 1)])
    k((null, 2))
    var c = C((null, 1))
    c.m((null, 2))
    var x: i64 = 3
    d((null, 1), x)
    amb((null, 2))
    g((null, 1))
    exact((null, 1))
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// Both take `(null, 2)` exactly: no conversion orders them.
// CHECK: tuple_literal_argument.k:38:{{[0-9]+}}: error [SC064E]: call to 'amb' is ambiguous
// Nothing deduces T from a `null`, as for a bare `null` at a `T?`.
// CHECK: tuple_literal_argument.k:39:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'g'
// CHECK: note [I900N]: candidate not viable: cannot convert argument of type '<literal>' to parameter 't'
// CHECK: tuple_literal_argument.k:40:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'exact'
// CHECK: note [I900N]: candidate not viable: cannot convert argument of type '<literal>' to parameter 't'
