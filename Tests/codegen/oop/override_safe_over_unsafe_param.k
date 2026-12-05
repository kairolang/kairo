// A method taking `*T` over a virtual taking `unsafe *T` overrides it, with
// the keyword or without: both are one parameter type, as two overloads that
// differ only so are one function (R052E). A method taking `*T?` over a
// virtual taking `*T` is a second overload: a call through the base runs the
// base's method.

class Ctx { var x: i32 }

class Base {
    virtual fn safe(self, c: unsafe *Ctx) -> i32 { return 1 }
    virtual fn kw(self, c: unsafe *Ctx) -> i32 { return 1 }
    virtual fn maybe(self, c: *Ctx) -> i32 { return 1 }
    virtual fn op finally(self) { }
}

class D derives Base {
    fn safe(self, c: *Ctx) -> i32 { return 2 }
    override fn kw(self, c: *Ctx) -> i32 { return 3 }
    fn maybe(self, c: *Ctx?) -> i32 { return 4 }
}

fn main() -> i32 {
    var c = Ctx{ x: 0 }
    var d = D()
    var b: *Base = &d
    if b->safe(unsafe &c) != 2 { return 1 }
    if b->kw(unsafe &c) != 3 { return 2 }
    if b->maybe(&c) != 1 { return 3 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe 2>&1 | %FileCheck %s --check-prefix=BUILD --allow-empty --implicit-check-not='C505W' --implicit-check-not='error ['
// RUN: %t.exe
// BUILD-NOT: SC150E
