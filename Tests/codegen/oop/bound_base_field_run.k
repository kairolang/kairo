// A field of a generic base, reached through a parameter whose bound names
// an instance of it: `A derives P<i32>` reads `total: T` as an i32, a
// static through `A::` and an instance's through the object alike.
//
// Each check returns its own code on failure; 0 is a pass.

class <T> P {
    pub static seen: [T] = []
    pub static last: *T? = null
    pub var    v:    T
    pub fn P(self, v: T) {
        self.v = v
    }
}

class N derives P<i32> {
    pub fn N(self, v: i32) {
        P<i32>::P(self, v)
    }
}

class M derives N {
    pub fn M(self, v: i32) {
        N::N(self, v)
    }
}

class <U> Q derives P<U> {
    pub fn Q(self, v: U) {
        P<U>::P(self, v)
    }
}

fn <A derives P<i32>> statics() -> i32 {
    A::seen.push(4)
    var x = A::seen[0]
    A::seen[0] = x + 3
    if A::last != null {
        return 90
    }

    return A::seen[0] + 1
}

fn <A derives P<i32>> fields(a: *A) -> i32 {
    var x = a->v
    a->v = x + 1
    return a->v * 2
}

fn <U, A derives P<U>> first(a: *A) -> U {
    var x: U = a->v
    return x
}

fn <A derives Q<i32>> two_up(a: *A) -> i32 {
    return a->v + 1
}

fn main() -> i32 {
    if statics<N>() != 8 {
        return 1
    }

    if P<i32>::seen[0] != 7 {
        return 2
    }

    var m = M(5)
    if fields(&m) != 12 {
        return 3
    }

    if m.v != 6 {
        return 4
    }

    if first<i32, M>(&m) != 6 {
        return 5
    }

    var q = Q<i32>(3)
    if two_up(&q) != 4 {
        return 6
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
