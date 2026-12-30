// A mixin base that nothing casts down to its class takes no object for part of
// one: it may be held by value and derived for another class, as any class. A
// cast from another mixin, a checked cast and a claim in `unsafe` say nothing
// about this one.

class <X derives Data<X>> Data {
    pub var h: i32 = 3
    pub fn twice(const self) -> i32 {
        return self.h * 2
    }

    pub fn claimed(self) -> *X {
        return unsafe (&self as unsafe *X as *X)
    }
}

class <X derives K<X>> K {
    pub fn me(self) -> *X {
        return &self as *X
    }
}

class Q derives K<Q>, Data<Q> { pub var q: i32 = 11 }

class W derives Data<Q> { }

fn copy(d: *Data<Q>) -> Data<Q> {
    return *d
}

fn main() {
    var q     = Q()
    var plain = Data<Q>()
    var w     = W()
    var c     = copy(&q)
    var sum   = plain.twice() + w.twice() + c.twice() + q.me()->q
}

// --- lit wiring -----------------------------------------------------------

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty
// CHECK-NOT: error [
