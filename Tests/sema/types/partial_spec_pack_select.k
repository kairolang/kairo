// A partial specialization whose pattern ends an argument list with its own
// type pack is selected by Kairo: the pack takes every argument left, none
// included, at the top level (`Traits<Box<T>, Args...>`) and nested in a
// record's arguments (`Nest<Tup<T...>>`, `Deep<*Tup<Box<T>, Args...>>`).
// Between two that match, the one whose pattern the other also matches is
// the more specialized (`Order<A, B, Rest...>` over `Order<A, Rest...>`);
// two with no order between them are ambiguous. Each body below has a member
// only it declares, so the body Kairo picked is the one whose member a use
// can name.
class <T> Box {
    var v: T
}

struct <...T> Tup { }

struct <R, ...Args> Traits {
    pub type Primary = R
}

struct <T, ...Args> Traits<Box<T>, Args...> {
    pub type Element = T
}

struct <R> Nest {
    pub type Primary = R
}

struct <...T> Nest<Tup<T...>> {
    pub type Packed = i32
}

struct <R> Deep {
    pub type Primary = R
}

struct <T, ...Args> Deep<*Tup<Box<T>, Args...>> {
    pub type Element = T
}

struct <A, ...Rest> Order {
    pub type Primary = A
}

struct <A, ...Rest> Order<*A, Rest...> {
    pub type One = A
}

struct <A, B, ...Rest> Order<*A, B, Rest...> {
    pub type Two = B
}

struct <A, ...Rest> Amb {
    pub type Primary = A
}

struct <A, ...Rest> Amb<*A, Rest...> {
    pub type Left = A
}

struct <A, B, ...Rest> Amb<A, *B, Rest...> {
    pub type Right = B
}

fn main() -> i32 {
    var a: Traits<Box<i32>>::Element          = 1   // the pack is empty
    var b: Traits<Box<i32>, i8, i16>::Element = 2
    var c: Traits<i32, i8>::Primary           = 3   // no Box: the primary
    var d: Nest<Tup<i8, i16>>::Packed         = 4
    var e: Nest<i8>::Primary                  = 5
    var f: Deep<*Tup<Box<i32>, i8>>::Element  = 6
    var g: Deep<*Tup<Box<i32>>>::Element      = 7   // empty, nested
    var h: Order<*i32>::One                   = 8   // only the first matches
    var i: Order<*i32, i8, i16>::Two          = 9   // both match: the second
    var j: Order<i32, i8>::Primary            = 10
    var k: Amb<*i32>::Left                    = 11
    var l: Amb<i32, *i8>::Right               = 12
    return a + b + c + d + e + f + g + h + i + j + k + l - 78
}

// The body that was not picked has no such member.
fn wrong() {
    var a: Traits<i32, i8>::Element
    var b: Traits<Box<i32>, i8>::Primary
    var c: Order<*i32, i8>::One
    var d: Nest<Tup<i8>>::Primary
}

fn ambiguous() {
    var a: Amb<*i32, *i8>::Left
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: partial_spec_pack_select.k:82:{{[0-9]+}}: error [R025E]: no type named 'Element' in 'Traits'
// CHECK: partial_spec_pack_select.k:83:{{[0-9]+}}: error [R025E]: no type named 'Primary' in 'Traits'
// CHECK: partial_spec_pack_select.k:84:{{[0-9]+}}: error [R025E]: no type named 'One' in 'Order'
// CHECK: partial_spec_pack_select.k:85:{{[0-9]+}}: error [R025E]: no type named 'Primary' in 'Nest'
// CHECK: partial_spec_pack_select.k:89:12: error [SC157E]: ambiguous partial specializations of 'Amb' for these arguments
// CHECK-NEXT: partial_spec_pack_select.k:56:1: note [SC157N]: matches this partial specialization
// CHECK-NEXT: partial_spec_pack_select.k:60:1: note [SC157N]: and this one, and neither is more specialized than the other
