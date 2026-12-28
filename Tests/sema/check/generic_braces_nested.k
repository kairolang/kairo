// Braces in a method of a plain record nested in a generic are judged where an
// instance of the generic is made, and those in a method with parameters of
// its own where the method is used, once per receiver: a field the
// specialization has only through its base, another instance of the same
// record, is not its own to initialize, and a number it has no room for does
// not go into a narrower one.

class <T> S { pub var k: i32 = 0 }
class <T> S<*T> derives S<T> { pub var z: i32 = 2; pub var q: *i32 }

struct <T> N { var a: i32 = 0; var b: i32 = 0 }
struct <T> N<*T> {
    var b: i32 = 0
    var a: i8  = 0
    fn N(self, n: i32) { }
}

class <T> Out {
    pub var g: i32 = 0
    pub class Node {
        pub var n: i32 = 0
        pub fn f(self) -> i32 {
            var s = S<T> { k: 7 }
            return s.k
        }
    }
}

class <T> Box {
    pub var g: i32 = 0
    fn <U> m(const self, u: U, n: i32) -> i32 {
        var p = N<T> { a: n, b: 2 }
        return p.b
    }
}

fn main() -> i32 {
    var a = Out<i32>::Node { }
    var o = Out<i32> { }
    var p = Out<*i32> { }
    var b = Box<i32> { }
    var c = Box<*i32> { }
    return a.f() + o.g + p.g + b.m(1.5, 3) + c.m(1.5, 3)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: error
// CHECK: k:40:{{[0-9]+}}: error [SC040E]: 'S<*i32>' has no field named 'k'
// CHECK: k:23:{{[0-9]+}}: note {{.*}}: the braces are written here
// CHECK-NOT: error
// CHECK: k:43:{{[0-9]+}}: error [SC028E]: field 'a' of 'N<*i32>' is a 'i8', and the braces give it a 'i32'
// CHECK: k:32:{{[0-9]+}}: note {{.*}}: the braces are written here
// CHECK-NOT: error
