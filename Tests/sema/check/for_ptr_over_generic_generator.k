// `for *x` over a call of a generic generator: its yields decide whether
// `x` points to const, as for a generator that is not generic, wherever it
// is declared. A computed value is a temporary, so a write through `x`
// is SC071E above or below the loop, for a generic function, a member of
// a generic record and a generic member of a plain record. A generator
// that yields a mutable place (its parameter) keeps a writable `x`, and
// one declared `-> yield *T` binds the yielded pointer.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s

fn <T> pick(a: T, b: T) -> T {
    return a
}

fn <T> above(v: T) -> yield T {
    yield pick(v, v)
}

fn main() -> i32 {
    for *a in above(5) {
        // CHECK: for_ptr_over_generic_generator.k:[[@LINE+1]]:9: error [SC071E]: cannot assign to '*a': 'a' points to const
        *a = 1
    }

    for *b in below(5) {
        // CHECK: for_ptr_over_generic_generator.k:[[@LINE+1]]:9: error [SC071E]: cannot assign to '*b': 'b' points to const
        *b = 1
    }

    var h = Held<i32>(3)
    for *c in h.sums(2) {
        // CHECK: for_ptr_over_generic_generator.k:[[@LINE+1]]:9: error [SC071E]: cannot update '*c': 'c' points to const
        *c += 1
    }

    var p = Plain()
    for *d in p.each(2) {
        // CHECK: for_ptr_over_generic_generator.k:[[@LINE+1]]:9: error [SC071E]: cannot assign to '*d': 'd' points to const
        *d = 1
    }

    var t = 0
    for *r in below(4) {
        t += *r
    }

    for *e in param_place(6) {
        *e = 7
    }

    var xs: [i32] = [1, 2]
    for *f in ptrs(&xs) {
        *f = 9
    }

    return t + xs[0]
}

fn <T> below(v: T) -> yield T {
    yield pick(v, v)
}

fn <T> param_place(v: T) -> yield T {
    yield v
}

fn <T> ptrs(xs: *[T]) -> yield *T {
    for var i: usize = 0; i < xs->size(); ++i {
        yield &(*xs)[i]
    }
}

class <T> Held {
    pub var v: T

    fn Held(self, x: T) {
        self.v = x
    }

    pub fn sums(self, k: T) -> yield T {
        yield pick(k, self.v)
    }
}

class Plain {
    pub fn <T> each(self, v: T) -> yield T {
        yield pick(v, v)
    }
}

// CHECK-NOT: error
