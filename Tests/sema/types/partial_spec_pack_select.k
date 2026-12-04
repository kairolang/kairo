// A partial specialization whose pattern ends an argument list with its own
// type pack is selected by Kairo: the pack takes every argument left, none
// included, at the top level (`Traits<Box<T>, Args...>`) and nested in a
// record's arguments (`Nest<Tup<T...>>`, `Deep<*Tup<Box<T>, Args...>>`).
// Between two that match, the one whose pattern the other also matches is
// the more specialized (`Order<*A, B, Rest...>` over `Order<*A, Rest...>`);
// two with no order between them are ambiguous. Each body below has a field
// only it declares, so the body Kairo picked is the one whose field a
// literal can name.
class <T> Box {
    var v: T
}

struct <...T> Tup { }

struct <R, ...Args> Traits {
    var prim: i32
}

struct <T, ...Args> Traits<Box<T>, Args...> {
    var part: i32
}

struct <R> Nest {
    var prim: i32
}

struct <...T> Nest<Tup<T...>> {
    var packed: i32
}

struct <R> Deep {
    var prim: i32
}

struct <T, ...Args> Deep<*Tup<Box<T>, Args...>> {
    var deep: i32
}

struct <A, ...Rest> Order {
    var prim: i32
}

struct <A, ...Rest> Order<*A, Rest...> {
    var one: i32
}

struct <A, B, ...Rest> Order<*A, B, Rest...> {
    var two: i32
}

struct <A, ...Rest> Amb {
    var prim: i32
}

struct <A, ...Rest> Amb<*A, Rest...> {
    var left: i32
}

struct <A, B, ...Rest> Amb<A, *B, Rest...> {
    var right: i32
}

fn main() -> i32 {
    var a = Traits<Box<i32>> { part: 1 }             // the pack is empty
    var b = Traits<Box<i32>, i8, i16> { part: 2 }
    var c = Traits<i32, i8> { prim: 3 }              // no Box: the primary
    var d = Nest<Tup<i8, i16>> { packed: 4 }
    var e = Nest<i8> { prim: 5 }
    var f = Deep<*Tup<Box<i32>, i8>> { deep: 6 }
    var g = Deep<*Tup<Box<i32>>> { deep: 7 }         // empty, nested
    var h = Order<*i32> { one: 8 }                   // only the first matches
    var i = Order<*i32, i8, i16> { two: 9 }          // both match: the second
    var j = Order<i32, i8> { prim: 10 }
    var k = Amb<*i32> { left: 11 }
    var l = Amb<i32, *i8> { right: 12 }
    return a.part + b.part + c.prim + d.packed + e.prim + f.deep + g.deep + h.one + i.two + j.prim + k.left + l.right - 78
}

// The body that was not picked has no such field.
fn wrong() {                                            // [wrong]
    var a = Traits<i32, i8> { part: 1 }                 // [wrong]
    var b = Traits<Box<i32>, i8> { prim: 1 }            // [wrong]
    var c = Order<*i32, i8> { one: 1 }                  // [wrong]
    var d = Nest<Tup<i8>> { prim: 1 }                   // [wrong]
    var e = Deep<*Tup<i32>> { deep: 1 }                 // [wrong]
}                                                       // [wrong]

// Both partials match and neither is the more specialized. The literal
// names the primary's field, which is the body an ambiguous instance keeps.
fn ambiguous() {                                        // [amb]
    var a = Amb<*i32, *i8> { prim: 1 }                  // [amb]
}                                                       // [amb]

// --- lit wiring -----------------------------------------------------------
// The ambiguity is reported after the bodies are typed, which the wrong
// fields stop, so each is asked of its own copy.
// RUN: sed 's|.*// \[amb\]$||' %s > %t.k
// RUN: { %kairo %t.k --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: :82:{{[0-9]+}}: error [SC040E]: 'Traits' has no field named 'part'
// CHECK: :83:{{[0-9]+}}: error [SC040E]: 'Traits' has no field named 'prim'
// CHECK: :84:{{[0-9]+}}: error [SC040E]: 'Order' has no field named 'one'
// CHECK: :85:{{[0-9]+}}: error [SC040E]: 'Nest' has no field named 'prim'
// CHECK: :86:{{[0-9]+}}: error [SC040E]: 'Deep' has no field named 'deep'
// RUN: sed 's|.*// \[wrong\]$||' %s > %t.amb.k
// RUN: { %kairo %t.amb.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=AMB --implicit-check-not="error ["
// AMB: :92:13: error [SC157E]: ambiguous partial specializations of 'Amb' for these arguments
// AMB-NEXT: :56:1: note [SC157N]: matches this partial specialization
// AMB-NEXT: :60:1: note [SC157N]: and this one, and neither is more specialized than the other
