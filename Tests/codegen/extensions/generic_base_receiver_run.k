// A member of `extend <T> P<T>`, reached through a class deriving an
// instance of P: T is the base instance's argument, as it is for a member
// P declares, and the receiver is passed as that base.
//
// Each check returns its own code on failure; 0 is a pass.

class <T> P {
    pub var v: T
    pub fn P(self, v: T) {
        self.v = v
    }
}

extend <T> P<T> {
    pub fn size(const self) -> i32 {
        return sizeof T as i32
    }

    pub fn get(const self) -> T {
        return self.v
    }

    pub fn set(self, x: T) {
        self.v = x
    }

    pub fn <V> both(const self, x: V) -> i32 {
        return (sizeof T + sizeof V) as i32
    }

    pub static fn width() -> i32 {
        return sizeof T as i32
    }

    pub static fn same(x: T) -> T {
        return x
    }
}

// Only an instance over a pointer has these.
extend <T> P<*T> {
    pub fn pointee(const self) -> i32 {
        return sizeof T as i32
    }
}

class First { pub var pad: i64 = 1 }

class N derives P<i32> {
    pub fn N(self, v: i32) {
        P<i32>::P(self, v)
    }

    pub fn inside(self) -> i32 {
        return self.get() + self.size()
    }
}

class M derives N {
    pub fn M(self, v: i32) {
        N::N(self, v)
    }
}

class Second derives First, P<i32> {
    pub fn Second(self, v: i32) {
        P<i32>::P(self, v)
    }
}

class <U> Q derives P<U> {
    pub fn Q(self, v: U) {
        P<U>::P(self, v)
    }

    pub fn inside(self) -> i32 {
        return self.size() + Q::width()
    }
}

class OfPointer derives P<*i64> {
    pub fn OfPointer(self, v: *i64) {
        P<*i64>::P(self, v)
    }
}

// Its own members hide the base's extension's.
class Own derives P<i32> {
    pub fn Own(self, v: i32) {
        P<i32>::P(self, v)
    }

    pub fn size(const self) -> i32 {
        return 90
    }

    pub static fn width() -> i32 {
        return 91
    }
}

fn <A derives P<i32>> bounded(a: *A) -> i32 {
    return a->size() + A::width()
}

fn methods() -> i32 {
    var n = N(5)
    if n.size() != 4 {
        return 1
    }

    var got = n.get()
    if got + 1 != 6 {
        return 2
    }

    n.set(8)
    if n.v != 8 {
        return 3
    }

    if n.both<i64>(1) != 12 {
        return 4
    }

    if n.both(true) != 5 {
        return 5
    }

    var *p = &n
    p->set(9)
    if p->get() != 9 {
        return 6
    }

    if N(3).get() != 3 {
        return 7
    }

    if n.inside() != 13 {
        return 8
    }

    var m = M(6)
    m.set(m.get() + 1)
    if m.v != 7 {
        return 9
    }

    var s = Second(4)
    s.set(s.get() + 1)
    if s.v != 5 || s.pad != 1 {
        return 10
    }

    var q = Q<i64>(7)
    if q.get() != 7 || q.inside() != 16 {
        return 11
    }

    var x: i64 = 2
    if OfPointer(&x).pointee() != 8 {
        return 12
    }

    if bounded(&n) != 8 {
        return 13
    }

    return 0
}

fn statics() -> i32 {
    if N::width() != 4 {
        return 20
    }

    if M::width() != 4 {
        return 21
    }

    if Q<i64>::width() != 8 {
        return 22
    }

    var x = N::same(3)
    if x + 1 != 4 {
        return 23
    }

    return 0
}

fn hidden() -> i32 {
    var o = Own(1)
    if o.size() != 90 {
        return 30
    }

    if Own::width() != 91 {
        return 31
    }

    if o.get() != 1 {
        return 32
    }

    return 0
}

fn main() -> i32 {
    var r = methods()
    if r == 0 {
        r = statics()
    }

    if r == 0 {
        r = hidden()
    }

    return r
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
