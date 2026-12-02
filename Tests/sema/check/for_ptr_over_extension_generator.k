// `for *x` over a call of an extension member generator: its yields decide
// whether `x` points to const, as for a member of the type's body, wherever
// the extension is declared. A computed value is a temporary, so a write
// through `x` is SC071E for a member of a plain extension and of a generic
// one, above or below the loop. A member that yields a field through
// `self` (a mutable place) keeps a writable `x`.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s

class Foo {
    pub var a: i32 = 1
}

class <T> Box {
    pub var v: T

    fn Box(self, x: T) {
        self.v = x
    }
}

fn <T> pick(a: T, b: T) -> T {
    return a
}

extend Foo {
    pub fn sq_above(self) -> yield i32 {
        yield self.a * self.a
    }
}

fn main() -> i32 {
    for *a in Foo().sq_above() {
        // CHECK: for_ptr_over_extension_generator.k:[[@LINE+1]]:9: error [SC071E]: cannot assign to '*a': 'a' points to const
        *a = 2
    }

    for *b in Foo().sq() {
        // CHECK: for_ptr_over_extension_generator.k:[[@LINE+1]]:9: error [SC071E]: cannot assign to '*b': 'b' points to const
        *b = 2
    }

    var bx = Box<i32>(3)
    for *c in bx.twice() {
        // CHECK: for_ptr_over_extension_generator.k:[[@LINE+1]]:9: error [SC071E]: cannot update '*c': 'c' points to const
        *c += 1
    }

    var f = Foo()
    for *d in f.field() {
        *d = 5
    }

    for *e in bx.place() {
        *e = 4
    }

    var t = 0
    for *r in Foo().sq() {
        t += *r
    }

    return t + f.a + bx.v
}

extend Foo {
    pub fn sq(self) -> yield i32 {
        yield self.a * self.a
    }

    pub fn field(self) -> yield i32 {
        yield self.a
    }
}

extend <T> Box<T> {
    pub fn twice(self) -> yield T {
        yield pick(self.v, self.v)
    }

    pub fn place(self) -> yield T {
        yield self.v
    }
}

// CHECK-NOT: error
