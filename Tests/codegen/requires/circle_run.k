// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s

// An associated type can ask back for the conformance it is part of: Walk
// asks that Item is Added, and the extension that makes it so asks for Walk.
// Such a conformance holds when nothing in the circle fails, and every
// member of the circle fails with the first one that does, whichever of them
// is asked for first

import std::io::println

interface Added { fn sum(const self) -> i32 }
interface Never { fn never(const self) -> i32 }

interface Walk {
    type Item impl Added
    fn kids(const self) -> i32
}

interface Walk2 {
    type Item impl Added
    fn kids(const self) -> i32
    fn none(const self) -> i32
}

class <T> Kids {
    pub fn Kids(self) { }
}

class <T> Kids2 {
    pub fn Kids2(self) { }
}

extend <T> Kids<T> impl Added requires T impl Walk || T impl Never {
    pub fn sum(const self) -> i32 { return 5 }
}

extend <T> Kids2<T> impl Added requires T impl Walk2 || T impl Never {
    pub fn sum(const self) -> i32 { return 6 }
}

interface Plain { fn plain(const self) -> i32 }

// the first side holds, whatever Walk says
class <T> Kids3 {
    pub fn Kids3(self) { }
}

extend <T> Kids3<T> impl Added requires T impl Plain || !(T impl Walk) {
    pub fn sum(const self) -> i32 { return 8 }
}

// no test but Walk itself: '!' over '||' and '!'
class <T> Kids4 {
    pub fn Kids4(self) { }
}

extend <T> Kids4<T> impl Added requires !(T impl Never || !(T impl Walk)) {
    pub fn sum(const self) -> i32 { return 9 }
}

// a comparison with a boolean literal is the test itself, or its negation
class <T> Kids5 {
    pub fn Kids5(self) { }
}

extend <T> Kids5<T> impl Added requires (T impl Walk) == true && false != (T impl Walk) {
    pub fn sum(const self) -> i32 { return 10 }
}

// Walk and its opposite: false whether the type is a Walk or not
class <T> Kids6 {
    pub fn Kids6(self) { }
}

extend <T> Kids6<T> impl Added requires T impl Walk && !(T impl Walk) {
    pub fn sum(const self) -> i32 { return 11 }
}

fn <T> pick(const s: T) -> i32 requires T impl Walk { return 1 }
fn <T> pick(const s: T) -> i32 requires !(T impl Walk) { return 0 }
fn <T> padd(const s: T) -> i32 requires T impl Added { return 1 }
fn <T> padd(const s: T) -> i32 requires !(T impl Added) { return 0 }
fn <T> asks(const s: T) -> i32 { eval if T impl Walk { return 1 } else { return 0 } }
fn <T> total(const s: T) -> i32 requires T impl Added { return s.sum() }

// its own child
class Tree {
    pub type Item = Kids<Tree>
    pub fn Tree(self) { }
    pub fn kids(const self) -> i32 { return 7 }
}

// two that name each other, both whole
class A {
    pub type Item = Kids<B>
    pub fn A(self) { }
    pub fn kids(const self) -> i32 { return 1 }
}

class B {
    pub type Item = Kids<A>
    pub fn B(self) { }
    pub fn kids(const self) -> i32 { return 2 }
}

// two that name each other, X without 'kids'
class X {
    pub type Item = Kids<Y>
    pub fn X(self) { }
}

class Y {
    pub type Item = Kids<X>
    pub fn Y(self) { }
    pub fn kids(const self) -> i32 { return 7 }
}

// the same two, asked for in the other order
class V {
    pub type Item = Kids<W>
    pub fn V(self) { }
}

class W {
    pub type Item = Kids<V>
    pub fn W(self) { }
    pub fn kids(const self) -> i32 { return 7 }
}

// three in a ring, the last without 'kids'
class R {
    pub type Item = Kids<S>
    pub fn R(self) { }
    pub fn kids(const self) -> i32 { return 7 }
}

class S {
    pub type Item = Kids<U>
    pub fn S(self) { }
    pub fn kids(const self) -> i32 { return 7 }
}

class U {
    pub type Item = Kids<R>
    pub fn U(self) { }
}

// the extension asks for more than the type has
class Bare {
    pub type Item = Kids2<Bare>
    pub fn Bare(self) { }
    pub fn kids(const self) -> i32 { return 7 }
}

class Known {
    pub type Item = Kids3<Known>
    pub fn Known(self) { }
    pub fn kids(const self) -> i32 { return 7 }
    pub fn plain(const self) -> i32 { return 1 }
}

class Twice {
    pub type Item = Kids4<Twice>
    pub fn Twice(self) { }
    pub fn kids(const self) -> i32 { return 7 }
}

class Same {
    pub type Item = Kids5<Same>
    pub fn Same(self) { }
    pub fn kids(const self) -> i32 { return 7 }
}

class Both {
    pub type Item = Kids6<Both>
    pub fn Both(self) { }
    pub fn kids(const self) -> i32 { return 7 }
}

fn main() -> i32 {
    // CHECK: 1 1 1 5
    println(f"{pick(Tree())} {padd(Kids<Tree>())} {asks(Tree())} {total(Kids<Tree>())}")
    // CHECK-NEXT: 1 1 1 1
    println(f"{padd(Kids<A>())} {pick(A())} {pick(B())} {padd(Kids<B>())}")
    // CHECK-NEXT: 0 0 0 0
    println(f"{pick(Y())} {pick(X())} {padd(Kids<Y>())} {padd(Kids<X>())}")
    // CHECK-NEXT: 0 0 0 0
    println(f"{padd(Kids<V>())} {padd(Kids<W>())} {pick(V())} {pick(W())}")
    // CHECK-NEXT: 0 0 0 0 0 0
    println(f"{pick(R())} {asks(S())} {pick(U())} {padd(Kids<R>())} {padd(Kids<S>())} {padd(Kids<U>())}")
    // CHECK-NEXT: 0 0
    println(f"{pick(Bare())} {padd(Kids2<Bare>())}")
    // CHECK-NEXT: 1 1 8
    println(f"{pick(Known())} {padd(Kids3<Known>())} {total(Kids3<Known>())}")
    // CHECK-NEXT: 1 1 9
    println(f"{pick(Twice())} {padd(Kids4<Twice>())} {total(Kids4<Twice>())}")
    // CHECK-NEXT: 1 1 10
    println(f"{pick(Same())} {padd(Kids5<Same>())} {total(Kids5<Same>())}")
    // CHECK-NEXT: 0 0 0
    println(f"{padd(Kids6<Both>())} {pick(Both())} {asks(Both())}")
    return 0
}
