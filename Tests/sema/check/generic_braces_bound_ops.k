// An operator used through an interface bound runs the member of the type the
// instance binds, whatever its form: the braces in it are judged for that
// type.

struct <T> N { var a: i32 = 0; var b: i32 = 0 }
struct <T> N<*T> {
    var b: i32 = 0
    var a: i8  = 0
    fn N(self, n: i32) { }
}

interface Neg {
    fn op -(const self) -> i32
}

interface Grow {
    fn op +=(self, n: i32)
}

class <T> Ext { pub var g: i32 = 0 }
extend <T> Ext<T> impl Neg {
    pub fn op -(const self) -> i32 {
        var p = N<T> { a: self.g, b: 2 }
        return p.a
    }
}

extend <T> Ext<T> impl Grow {
    pub fn op +=(self, n: i32) {
        var p = N<T> { a: n, b: 2 }
        self.g += p.b
    }
}

fn <B impl Neg> neg(b: *const B) -> i32 {
    return -*b
}

fn <B impl Grow> grow(b: *B) {
    *b += 300
}

fn main() -> i32 {
    var a = Ext<i32> { }
    var c = Ext<*i32> { }
    var n = neg(const &a)
    grow(&a)
    n += neg(const &c)
    grow(&c)
    return n
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: error
// CHECK-DAG: k:48:{{[0-9]+}}: error [SC028E]: field 'a' of 'N<*i32>' is a 'i8', and the braces give it a 'const i32'
// CHECK-DAG: k:49:{{[0-9]+}}: error [SC028E]: field 'a' of 'N<*i32>' is a 'i8', and the braces give it a 'i32'
// CHECK-NOT: error
