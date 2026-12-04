// A generic instance written only as the qualifier of a member type is a
// use of that instance like any other: an unmet `impl` bound is SC162E at
// the qualifier, an ambiguous partial selection is SC157E there, and a
// member the selected body does not declare is R025E when every partial of
// the template is one the registry selects. A conforming argument, and a
// member the selected partial declares, are accepted.
interface Named {
    fn name(self) -> i32
}

class Good {
    pub fn Good(self) { }

    pub fn name(self) -> i32 { return 1 }
}

struct <T impl Named> Holder {
    type Element = T
}

struct <A, B> Amb { }

struct <A, B> Amb<*A, B> {
    type Left = A
}

struct <A, B> Amb<A, *B> {
    type Left = B
}

class <T> Box {
    var v: T
}

struct <R> Plain { }

struct <T> Plain<Box<T>> {
    pub type P = T
}

type Fine = Holder<Good>::Element
type Picked = Amb<*i32, i8>::Left
type Inner = Plain<Box<u8>>::P

type Unmet = Holder<i32>::Element                 // [bound]
type Missing = Plain<i32>::Element                // [missing]

fn main() -> i32 {
    var a: Amb<*i32, *i8>::Left = 1               // [amb]
    var g: Fine = Good()
    var p: Picked = 2
    var q: Inner = 3
    return g.name() + p + (q as i32)
}

// --- lit wiring -----------------------------------------------------------
// RUN: sed -e 's|.*// \[bound\]$||' -e 's|.*// \[missing\]$||' -e 's|.*// \[amb\]$||' %s > %t.ok.k
// RUN: %kairo %t.ok.k --type-check-only 2>&1 | %FileCheck %s --allow-empty --check-prefix=OK --implicit-check-not="error ["
// OK-NOT: error
//
// RUN: sed -e 's|.*// \[missing\]$||' -e 's|.*// \[amb\]$||' %s > %t.bound.k
// RUN: { %kairo %t.bound.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=BOUND --implicit-check-not="error ["
// BOUND: :45:14: error [SC162E]: 'i32' does not conform to 'Named': no member 'name' with the requirement's signature
// BOUND: :17:9: note [I900N]: required by this bound
//
// RUN: sed -e 's|.*// \[bound\]$||' -e 's|.*// \[amb\]$||' %s > %t.missing.k
// RUN: { %kairo %t.missing.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=MISSING --implicit-check-not="error ["
// MISSING: :46:28: error [R025E]: no type named 'Element' in 'Plain'
//
// RUN: sed -e 's|.*// \[bound\]$||' -e 's|.*// \[missing\]$||' %s > %t.amb.k
// RUN: { %kairo %t.amb.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=AMB
// AMB: :49:12: error [SC157E]: ambiguous partial specializations of 'Amb' for these arguments
// AMB-NEXT: :23:1: note [SC157N]: matches this partial specialization
// AMB-NEXT: :27:1: note [SC157N]: and this one, and neither is more specialized than the other
