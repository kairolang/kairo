// A generic member with a bounded parameter, declared in two extends whose
// bounds differ, is one overload set. Where only one extend's bound holds for
// the receiver, that member is the call's; where both hold and one bound
// includes the other, the stricter one wins. Each call is written with its
// generic argument and inferred from the argument; the program exits 0 only
// when every call reached the member the rules pick.

interface Small {
    fn small(const self) -> i32
}

interface Big {
    fn big(const self) -> i32
}

class A {
    pub fn A(self) { }
}

class B {
    pub fn B(self) { }
}

class D {
    pub fn D(self) { }
}

extend A impl Small {
    fn small(const self) -> i32 = 1
}

extend A impl Big {
    fn big(const self) -> i32 = 2
}

extend B impl Small {
    fn small(const self) -> i32 = 3
}

extend D impl Big {
    fn big(const self) -> i32 = 4
}

class <T> Box {
    pub var v: T
}

// Disjoint receiver bounds: one of the two applies to a receiver that
// implements only one interface.
extend <T impl Small> Box<T> {
    pub fn <C impl Small> by_small(self, const c: C) -> i32 = 20 + c.small()
}

extend <T impl Big> Box<T> {
    pub fn <C impl Small> by_small(self, const c: C) -> i32 = 30 + c.small()
}

// The argument's bound differs too.
extend <T impl Small> Box<T> {
    pub fn <C impl Small> by_arg(self, const c: C) -> i32 = 40 + c.small()
}

extend <T impl Big> Box<T> {
    pub fn <C impl Big> by_arg(self, const c: C) -> i32 = 50 + c.big()
}

// Nested bounds: an unbounded extend and a bounded one declare the member;
// for a receiver that meets the bound the bounded one wins.
extend <T> Box<T> {
    pub fn <C impl Small> nested(self, const c: C) -> i32 = 60 + c.small()
}

extend <T impl Small> Box<T> {
    pub fn <C impl Small> nested(self, const c: C) -> i32 = 70 + c.small()
}

fn main() -> i32 {
    var sb = Box<B> { v: B() }
    var bd = Box<D> { v: D() }
    var sa = Box<A> { v: A() }

    var r = 0
    r += (sb.by_small<A>(A()) - 21) + (sb.by_small(B()) - 23)
    r += (bd.by_small<A>(A()) - 31) + (bd.by_small(B()) - 33)
    r += (sb.by_arg<A>(A()) - 41) + (bd.by_arg<D>(D()) - 54) + (bd.by_arg(D()) - 54)
    r += (sa.nested<B>(B()) - 73) + (sb.nested(A()) - 71)
    return r
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error

// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
