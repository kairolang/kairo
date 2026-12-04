// A local declared `*Decl?` in a `: type` body, initialised from a call only
// the instance resolves (CRTP `self.dyn()`), is a proven nullable: unwrap! in
// an if-expression arm, unwrap! in a statement and a read after an
// `== &null` guard all lower as in a concrete body. The local's type is
// written out: an inferred local there (`var b = ...`, `var *b? = ...`) has
// no type until the instance, so none of the three applies to it.

class Decl {
    pub var range: i32 = 7
    fn Decl(self) { }
}

class Ctx {
    pub var d: *Decl? = null
    fn Ctx(self) { }
    fn body_of(self, x: *Decl) -> *Decl? {
        return self.d
    }
}

class <T: type> Mixin {
    fn dyn(self) -> *T {
        return &self as *T
    }

    fn arm(self, d: *Decl) -> i32 {
        var body: *Decl? = self.dyn()->ctx()->body_of(d)
        var fwd:  *Decl  = if (body != &null) => (unwrap!(body)) else => d
        return fwd->range
    }

    fn stmt(self, d: *Decl) -> i32 {
        var body: *Decl? = self.dyn()->ctx()->body_of(d)
        var fwd:  *Decl  = d
        if body != &null {
            fwd = unwrap!(body)
        }

        return fwd->range
    }

    fn guard(self, d: *Decl) -> i32 {
        var b: *Decl? = self.dyn()->ctx()->body_of(d)
        if b == &null {
            return 1
        }

        return b->range
    }
}

class User derives Mixin<User> {
    pub var c: Ctx = Ctx()
    fn User(self) { }
    fn ctx(self) -> *Ctx {
        return &self.c
    }
}

fn main() -> i32 {
    var hit  = Decl()
    var miss = Decl()
    miss.range = 2
    var u = User()
    u.c.d = &hit
    var without = User()
    // 7 + 7 + 7 through the body, 2 + 2 + 1 without one
    var through = u.arm(&miss) + u.stmt(&miss) + u.guard(&miss)
    return through * 10 + without.arm(&miss) + without.stmt(&miss) + without.guard(
        &miss,
    )
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -fduck-generics --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -fduck-generics -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 215
