// An array field with as many elements in another shape is another field:
// braces of a generic body that fill the first declaration's rows do not
// build a specialization with longer ones, nor two arrays that share a
// total. Each is an error at the use that makes the instance.

struct <T> D {
    var a: [[i32; 2]; 3] = [[0, 0], [0, 0], [0, 0]]
    fn D(self, n: i32) { }
}

struct <T> D<*T> {
    var a: [[i32; 3]; 2] = [[0, 0, 0], [0, 0, 0]]
    fn D(self, n: i32) { }
}

struct <T> E { var a: [i32; 2] = [0, 0]; var b: [i32; 2] = [0, 0] }
struct <T> E<*T> { var a: [i32; 3] = [0, 0, 0]; var b: [i32; 1] = [0] }

fn <T> rows(t: T) -> i32 {
    var d = D<T> { a: [[1, 2], [3, 4], [5, 6]] }
    return d.a[1][0]
}

fn <T> split(t: T) -> i32 {
    var e = E<T> { a: [1, 2], b: [3, 4] }
    return e.b[0]
}

fn main() -> i32 {
    var x: i32 = 5
    var n      = rows(1) + split(1)
    return n + rows(&x) + split(&x)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: error
// CHECK: k:32:{{[0-9]+}}: error [SC028E]: field 'a' of 'D<*i32>'
// CHECK-NOT: error
// CHECK: k:32:{{[0-9]+}}: error [SC028E]: field 'a' of 'E<*i32>'
// CHECK-NOT: error
