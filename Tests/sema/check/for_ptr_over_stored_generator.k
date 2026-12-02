// `for *x` over a generator value the loop cannot see into (a local, a
// call of a function that returns a `Yield<T>`) points to const: no `yield`
// is in view, so a write through `x` could land in a temporary. A pointer
// binder that does not say `const` is an error with a fix-it adding it,
// and a write through it is SC071E. `for const *x` and `for x` are fine. A
// direct call of a generator is still read off its yields, generic ones
// included.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["

class Bag {
    pub var a:   [i32]
    pub var buf: *i32

    fn Bag(self, p: *i32) {
        self.a   = [1, 2]
        self.buf = p
    }

    pub fn squares(const self) -> yield i32 {
        yield 4
    }

    pub fn pairs(const self) -> yield (i32, i32) {
        yield (1, 2)
    }

    pub fn places(const self) -> yield i32 {
        yield self.buf[0]
    }
}

fn <T> twice(v: T) -> yield T {
    yield v
    yield v
}

fn handed(b: *Bag) -> Yield<i32> {
    return b->squares()
}

fn main() -> i32 {
    var cell = 0
    var b    = Bag(&cell)
    var t    = 0

    var g = b.squares()
    // CHECK: for_ptr_over_stored_generator.k:[[@LINE+4]]:9: error [SC001E]: 'for *x' over the generator value 'g' points to const: the loop cannot see what it yields, so a write through 'x' could be lost; write 'for const *x'
    // CHECK-NEXT: fix-it:"{{.*}}for_ptr_over_stored_generator.k":{[[@LINE+3]]:9-[[@LINE+3]]:11}:"const *x"
    // CHECK-NEXT: for_ptr_over_stored_generator.k:[[@LINE-3]]:{{[0-9]+}}: note [I900N]: 'g' holds the generator; iterate a call of it in the loop header to write through what it yields
    // CHECK: for_ptr_over_stored_generator.k:[[@LINE+2]]:9: error [SC071E]: cannot assign to '*x': 'x' points to const
    for *x in g {
        *x = 1
    }

    var r = b.squares()
    // CHECK: for_ptr_over_stored_generator.k:[[@LINE+2]]:9: error [SC001E]: 'for *y' over the generator value 'r' points to const
    // CHECK: fix-it:"{{.*}}for_ptr_over_stored_generator.k":{[[@LINE+1]]:9-[[@LINE+1]]:11}:"const *y"
    for *y in r {
        t += *y
    }

    var u = b.squares()
    // CHECK: for_ptr_over_stored_generator.k:[[@LINE+2]]:9: error [SC001E]: 'for unsafe *q' over the generator value 'u' points to const
    // CHECK: fix-it:"{{.*}}for_ptr_over_stored_generator.k":{[[@LINE+1]]:9-[[@LINE+1]]:18}:"const unsafe *q"
    for unsafe *q in u {
        t += unsafe *q
    }

    var h = handed(&b)
    // CHECK: for_ptr_over_stored_generator.k:[[@LINE+1]]:9: error [SC001E]: 'for *w' over the generator value 'h' points to const
    for *w in h {
        t += *w
    }

    // CHECK: for_ptr_over_stored_generator.k:[[@LINE+1]]:9: error [SC001E]: 'for *m' over the generator value 'handed(&b)' points to const
    for *m in handed(&b) {
        t += *m
    }

    var pr = b.pairs()
    // CHECK: for_ptr_over_stored_generator.k:[[@LINE+2]]:13: error [SC001E]: 'for *v' over the generator value 'pr' points to const
    // CHECK: fix-it:"{{.*}}for_ptr_over_stored_generator.k":{[[@LINE+1]]:13-[[@LINE+1]]:15}:"const *v"
    for (k, *v) in pr {
        t += k + *v
    }

    var c = b.squares()
    for const *e in c {
        t += *e
    }

    var d = b.squares()
    for f in d {
        t += f
    }

    for *p in twice(3) {
        t += *p
    }

    for *z in b.places() {
        *z = 7
    }

    return t + cell
}
