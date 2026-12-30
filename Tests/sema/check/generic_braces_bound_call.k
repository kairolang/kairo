// A call through an interface bound runs the member of the type the instance
// binds: the braces in it are judged for that type, as at a direct call. A
// number the field of a specialization has no room for is an error at the use
// that makes the instance, whether the class or an extension meets the
// interface.

struct <T> N { var a: i32 = 0; var b: i32 = 0 }
struct <T> N<*T> {
    var b: i32 = 0
    var a: i8  = 0
    fn N(self, n: i32) { }
}

interface Maker {
    fn <U> m(const self, u: U, n: i32) -> i32
}

interface Plain {
    fn p(const self, n: i32) -> i32
}

class <T> Box impl Maker {
    pub var g: i32 = 0
    pub fn <U> m(const self, u: U, n: i32) -> i32 {
        var p = N<T> { a: n, b: 2 }
        return p.a
    }
}

class <T> Ext { pub var g: i32 = 0 }
extend <T> Ext<T> impl Maker {
    pub fn <U> m(const self, u: U, n: i32) -> i32 {
        var p = N<T> { a: n, b: 2 }
        return p.a
    }
}

extend <T> Ext<T> impl Plain {
    pub fn p(const self, n: i32) -> i32 {
        var p = N<T> { a: n, b: 2 }
        return p.a
    }
}

fn <B impl Maker> run(b: *const B) -> i32 {
    return b->m(1.5, 300)
}

fn <B impl Plain> plain(b: *const B) -> i32 {
    return b->p(300)
}

fn main() -> i32 {
    var a = Box<i32> { }
    var c = Box<*i32> { }
    var d = Ext<i32> { }
    var e = Ext<*i32> { }
    var n = run(const &a) + run(const &d) + plain(const &d)
    n += run(const &c)
    n += run(const &e)
    n += plain(const &e)
    return n
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: error
// CHECK-DAG: k:59:{{[0-9]+}}: error [SC028E]: field 'a' of 'N<*i32>' is a 'i8', and the braces give it a 'i32'
// CHECK-DAG: k:60:{{[0-9]+}}: error [SC028E]: field 'a' of 'N<*i32>' is a 'i8', and the braces give it a 'i32'
// CHECK-DAG: k:61:{{[0-9]+}}: error [SC028E]: field 'a' of 'N<*i32>' is a 'i8', and the braces give it a 'i32'
// CHECK-NOT: error
