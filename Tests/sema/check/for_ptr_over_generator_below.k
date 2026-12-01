// `for *x` over a generator declared below the loop: the generator's
// yields decide whether `x` points to const, as for one declared above.
// A computed value and a field read through `const self` are not places
// the generator owns, so a write through `x` is SC071E; a generator that
// yields a mutable place keeps a writable `x`.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s

fn main() -> i32 {
    var cell = 0
    var b    = Bag(&cell)
    for *y in squares(&b) {
        // CHECK: for_ptr_over_generator_below.k:[[@LINE+1]]:9: error [SC071E]: cannot assign to '*y': 'y' points to const
        *y = 100
    }

    for *x in b.vals() {
        // CHECK: for_ptr_over_generator_below.k:[[@LINE+1]]:9: error [SC071E]: cannot update '*x': 'x' points to const
        *x += 1
    }

    var t = 0
    for *r in squares(&b) {
        t += *r
    }

    for *z in b.places() {
        *z = 7
    }

    return t + cell
}

fn squares(b: *Bag) -> yield i32 {
    yield b->a[0] * b->a[0]
    yield 4
}

class Bag {
    pub var a:   [i32]
    pub var buf: *i32

    fn Bag(self, p: *i32) {
        self.a   = [1, 2]
        self.buf = p
    }

    pub fn vals(const self) -> yield i32 {
        for var i: usize = 0; i < self.a.size(); ++i {
            yield self.a[i]
        }
    }

    pub fn places(const self) -> yield i32 {
        yield self.buf[0]
    }
}

// CHECK-NOT: error
