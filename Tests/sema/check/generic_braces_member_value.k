// A static member template read as a value is made by its use as a call's is:
// the braces in it are judged for the type it is named through.

struct <T> N { var a: i32 = 0; var b: i32 = 0 }
struct <T> N<*T> {
    var b: i32 = 0
    var a: i8  = 0
    fn N(self, n: i32) { }
}

class <T> Box {
    pub var g: i32 = 0
    pub static fn <U> make(u: U, n: i32) -> i32 {
        var p = N<T> { a: n, b: 2 }
        return p.a
    }
}

fn main() -> i32 {
    var g = Box<i32>::make<f64>
    var f = Box<*i32>::make<f64>
    return f(1.5, 300) + g(1.5, 300)
}

// a generic function names it through a record that only its instances know
class <T> Case {
    pub var g: i32 = 0
    pub static fn <U> make(u: U, n: i32) -> i32 {
        var p = N<T> { a: n, b: 2 }
        return p.a
    }
}

fn <T> via(t: T) -> i32 {
    var f = Case<T>::make<f64>
    return f(1.5, 300)
}

fn use(y: *i32) -> i32 {
    return via(1) + via(y)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: error
// CHECK: k:21:{{[0-9]+}}: error [SC028E]: field 'a' of 'N<*i32>' is a 'i8', and the braces give it a 'i32'
// CHECK-NOT: error
// CHECK: k:40:{{[0-9]+}}: error [SC028E]: field 'a' of 'N<*i32>' is a 'i8', and the braces give it a 'i32'
// CHECK-NOT: error
