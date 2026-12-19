// A generic member with a bounded parameter declared in two extends with
// different bounds: when both extends apply to the receiver and neither bound
// includes the other, the call is ambiguous (SC064E), written with its
// generic argument or inferred; when only one applies the call is fine.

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

extend A impl Small {
    fn small(const self) -> i32 = 1
}

extend A impl Big {
    fn big(const self) -> i32 = 2
}

extend B impl Small {
    fn small(const self) -> i32 = 3
}

class <T> Box {
    pub var v: T
}

extend <T impl Small> Box<T> {
    pub fn <C impl Small> by_small(self, const c: C) -> i32 = 20 + c.small()
}

extend <T impl Big> Box<T> {
    pub fn <C impl Small> by_small(self, const c: C) -> i32 = 30 + c.small()
}

fn main() -> i32 {
    var sa       = Box<A> { v: A() }
    var sb       = Box<B> { v: B() }
    var ok       = sb.by_small(B()) + sb.by_small<A>(A())
    var inferred = sa.by_small(A())
    // CHECK: extension_bounded_param_ambiguous.k:[[@LINE-1]]:{{[0-9]+}}: error [SC064E]: call to 'by_small' is ambiguous
    var written = sa.by_small<B>(B())
    // CHECK: extension_bounded_param_ambiguous.k:[[@LINE-1]]:{{[0-9]+}}: error [SC064E]: call to 'by_small' is ambiguous
    return ok + inferred + written
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
