// A value in braces of a generic body for an array field whose length is a
// value parameter is not supported yet at an instance whose specialization is
// built through a constructor: the class takes one value per element, and the
// body does not know how many. The error is at the use that makes the instance;
// every instance an aggregate serves takes the literal. Left out, the field
// takes its default.

struct <T, eval N: usize> Buf { var n: i32 = 0; var a: [i32; N] }

struct <T, eval N: usize> Buf<*T, N> {
    var n: i32      = 0
    var a: [i32; N]
    fn Buf(self, n: i32) { }
}

struct <T, eval N: usize> Raw { var n: i32 = 0; var a: [i32; N] }
struct <T, eval N: usize> Raw<*T, N> { var a: [i32; N]; var n: i32 = 0 }

fn <T> given(t: T) -> Buf<T, 2> {
    return Buf<T, 2> { n: 1, a: [1, 2] }
}

fn <T> left_out(t: T) -> Buf<T, 2> {
    return Buf<T, 2> { n: 1 }
}

fn <T> raw(t: T) -> Raw<T, 2> {
    return Raw<T, 2> { n: 1, a: [1, 2] }
}

fn main() -> i32 {
    var x: i32 = 5
    given(1)
    left_out(1)
    left_out(&x)
    raw(1)
    raw(&x)
    given(&x)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: error
// CHECK: k:38:5: error [SC116E]: a value for 'a', an array field sized by a value parameter, is not yet supported in braces that 'Buf<*i32, 2>' builds through a constructor
// CHECK: k:20:{{[0-9]+}}: note {{.*}}: the braces are written here
// CHECK-NOT: error
