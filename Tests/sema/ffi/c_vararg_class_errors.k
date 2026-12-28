// A value C's `...` cannot carry is SC245E, one diagnostic for every
// kind: a class the backend cannot copy as its bytes (a destructor or a
// transfer constructor of its own), a container, a `fn` value, and a
// nullable, tuple or enum that holds one. The hint comes from the class:
// its one `@implicit op as` to a pointer, spelled through the method that
// returns the same pointer when there is exactly one, else as the cast;
// with none there is no fix-it. Plain values, pointers, literals and a
// struct or class of plain fields pass.

ffi "c" import "stdio.h"

class Own {
    pub var v: i32
    fn Own(self, v: i32) { self.v = v }
    @copy fn Own(self, const other: Self) { self.v = other.v }
    fn op finally(self) { }
}

class Mv {
    pub var v: i32
    fn Mv(self, v: i32) { self.v = v }
    @move fn Mv(self, other: Self) { self.v = other.v }
    fn op finally(self) { }
}

class Handle {
    pub var p: *const u8
    fn Handle(self, p: *const u8) { self.p = p }
    @copy fn Handle(self, const other: Self) { self.p = other.p }
    fn op finally(self) { }
    @implicit pub fn op as (const self) -> *const u8 { return self.p }
}

class Plain {
    pub var v: i32
    fn Plain(self, v: i32) { self.v = v }
}

struct Pod {
    var a: i32
    var b: i32
}

enum Held { Text { s: string }, Num { n: i32 } }

fn add1(x: i32) -> i32 { return x + 1 }

fn main() {
    var o = Own(1)
    var m = Mv(2)
    var b: u8 = 7
    var h = Handle(const &b)
    var s: string = "hi".copy()
    var v: [i32] = [1, 2]
    var mp: {i32: i32} = {1: 2}
    var n: Own? = Own(3)
    var t = (1, Own(4))
    var e = Held::Num { n: 5 }
    var k = 3
    var f = fn (x: i32) -> i32 { return x + k }
    var c = true
    printf("%d\n", o)
    printf("%d\n", m)
    printf("%p\n", h)
    printf("%p\n", if (c) => (Handle(const &b)) else => Handle(const &b))
    printf("%s\n", s.c_str())
    printf("%d\n", v)
    printf("%d\n", mp)
    printf("%d\n", n)
    printf("%d\n", t)
    printf("%d\n", e)
    printf("%p\n", f)

    var p = Pod { a: 1, b: 2 }
    var pl = Plain(5)
    var ni: i32? = 6
    var ti = (1, 2)
    printf("%d %p %s %s\n", 1, &b, "lit", s.c_str().c_ptr())
    printf("%d %d %d %d\n", p, pl, ni, ti)
    printf("%p\n", add1)
}

// --- lit wiring -----------------------------------------------------------

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["
// DIAG: {{.*}}c_vararg_class_errors.k:62:20: error [SC245E]: a 'Own' cannot pass through C's '...'; pass one of its fields or a pointer to it
// DIAG-NEXT: {{.*}}c_vararg_class_errors.k:12:1: note [{{.*}}]: 'Own' is declared here
// DIAG: {{.*}}c_vararg_class_errors.k:63:20: error [SC245E]: a 'Mv' cannot pass through C's '...'; pass one of its fields or a pointer to it
// DIAG-NEXT: {{.*}}c_vararg_class_errors.k:19:1: note [{{.*}}]: 'Mv' is declared here
// DIAG: {{.*}}c_vararg_class_errors.k:64:20: error [SC245E]: a 'Handle' cannot pass through C's '...'; pass its pointer with 'as *const u8'
// DIAG-NEXT: fix-it:"{{.*}}":{64:20-64:20}:"("
// DIAG-NEXT: fix-it:"{{.*}}":{64:21-64:21}:" as *const u8)"
// DIAG-NEXT: {{.*}}c_vararg_class_errors.k:26:1: note [{{.*}}]: 'Handle' is declared here
// DIAG: {{.*}}c_vararg_class_errors.k:65:20: error [SC245E]: a 'Handle' cannot pass through C's '...'; pass its pointer with 'as *const u8'
// DIAG-NEXT: fix-it:"{{.*}}":{65:20-65:20}:"(("
// DIAG-NEXT: fix-it:"{{.*}}":{65:73-65:73}:") as *const u8)"
// DIAG-NEXT: {{.*}}c_vararg_class_errors.k:26:1: note [{{.*}}]: 'Handle' is declared here
// DIAG: {{.*}}c_vararg_class_errors.k:66:20: error [SC245E]: a 'CString' cannot pass through C's '...'; pass its pointer with '.c_ptr()'
// DIAG-NEXT: fix-it:"{{.*}}":{66:29-66:29}:".c_ptr()"
// DIAG-NEXT: {{.*}}string.k:{{[0-9]+}}:{{[0-9]+}}: note [{{.*}}]: 'CString' is declared here
// DIAG: {{.*}}c_vararg_class_errors.k:67:20: error [SC245E]: a '[i32]' cannot pass through C's '...'; pass one of its fields or a pointer to it
// DIAG: {{.*}}c_vararg_class_errors.k:68:20: error [SC245E]: a '{i32: i32}' cannot pass through C's '...'; pass one of its fields or a pointer to it
// DIAG: {{.*}}c_vararg_class_errors.k:69:20: error [SC245E]: a 'Own?' cannot pass through C's '...'; pass one of its fields or a pointer to it
// DIAG: {{.*}}c_vararg_class_errors.k:70:20: error [SC245E]: a '(i32, Own)' cannot pass through C's '...'; pass one of its fields or a pointer to it
// DIAG: {{.*}}c_vararg_class_errors.k:71:20: error [SC245E]: a 'Held' cannot pass through C's '...'; pass one of its fields or a pointer to it
// DIAG-NEXT: {{.*}}c_vararg_class_errors.k:44:1: note [{{.*}}]: 'Held' is declared here
// DIAG: {{.*}}c_vararg_class_errors.k:72:20: error [SC245E]: a 'fn (i32) -> i32' cannot pass through C's '...'; pass one of its fields or a pointer to it
