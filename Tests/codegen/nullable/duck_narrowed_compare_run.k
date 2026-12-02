// A proven `x: *B?` in a `: type` body is read as its value by `==` and
// `!=` when the other side's type is the instance's (a call through `D` or
// through the CRTP `self.dyn()`), so it compares with a pointer of a base
// class, either operand order. Upcasting it and passing it to a `*Base`
// parameter in the same bodies read the value as in a concrete body. When
// the instance's side is itself a `*B?`, the value compares with it as the
// nullable would.

class Base { pub var v: i32 = 1 }
class A derives Base { }
class B derives Base { }

fn take(p: *Base) -> i32 {
    return p->v
}

class Ctx {
    pub var b: *B? = null
    pub var a: *A? = null
    fn Ctx(self) { }
    fn find(self) -> *B? {
        return self.b
    }

    fn same(self) -> *Base {
        return unwrap!(self.b)
    }

    fn other(self) -> *Base {
        return unwrap!(self.a)
    }
}

class <D: type> User {
    fn User(self) { }

    fn eq(self, d: *D) -> i32 {
        var x: *B? = d->find()
        var y: *B? = x
        if x == &null {
            return 0
        }

        var r = 0
        if x == d->same() {
            r += 1
        }

        if d->same() == x {
            r += 2
        }

        if x != d->other() {
            r += 4
        }

        if y == &null {
            return 0
        }

        if d->other() != y {
            r += 8
        }

        // The other side a `*B?` at the instance: the value against the
        // nullable, equal when it holds the same pointer.
        if x == d->find() {
            r += 16
        }

        if d->find() == x {
            r += 32
        }

        return r
    }

    fn up(self, d: *D) -> i32 {
        var x: *B? = d->find()
        if x == &null {
            return 0
        }

        var p: *Base = x
        return p->v + take(x)
    }
}

class <T: type> Mix {
    fn Mix(self) { }
    priv inline fn dyn(self) -> unsafe *T {
        return unsafe ((&self) as *T)
    }

    fn run(self) -> i32 {
        var x: *B? = self.dyn()->ctx->find()
        if x != &null {
            var r = 0
            if x == self.dyn()->ctx->same() {
                r += 1
            }

            if x != self.dyn()->ctx->other() {
                r += 2
            }

            var p: *Base = x
            return r + p->v + take(x)
        }

        return 0
    }
}

class Impl derives Mix<Impl> {
    pub var ctx: *Ctx
    fn Impl(self, c: *Ctx) {
        self.ctx = c
    }
}

fn main() -> i32 {
    var b = B()
    var a = A()
    b.v = 2
    var c = Ctx()
    c.b = &b
    c.a = &a
    var u = User<Ctx>()
    var m = Impl(&c)
    // 63 + 4 + (3 + 4) = 74
    return u.eq(&c) + u.up(&c) + m.run()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -fduck-generics --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -fduck-generics -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 74
