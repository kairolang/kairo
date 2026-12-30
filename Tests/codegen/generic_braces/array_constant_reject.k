// An array literal in braces of a generic body is refused at the use whose
// instance cannot take it, as the concrete type refuses it: a number an element
// has no room for, a fraction for an integer, another length, another shape. The
// braces are right for the first declaration, and no value is cut or left out.

struct <T> B { var a: [i32; 2] }
struct <T> B<*T> { var a: [i8; 2] }
struct <T> F { var a: [f32; 2] }
struct <T> F<*T> { var a: [i32; 2] }
struct <T> L { var a: [f32; 2] }
struct <T> L<*T> { var a: [f64; 3] }
struct <T> S { var a: [f32; 2] }
struct <T> S<*T> { var a: [[f64; 1]; 2] }

fn <T> bytes(t: T) -> B<T> {
    return B<T> { a: [1, 300] }
}

fn <T> points(t: T) -> F<T> {
    return F<T> { a: [0.0; 2] }
}

fn <T> fewer(t: T) -> L<T> {
    return L<T> { a: [0.1, 0.2] }
}

fn <T> shape(t: T) -> S<T> {
    return S<T> { a: [0.1, 0.2] }
}

fn first() {
    var b = bytes(1)
    var p = points(1)
    var l = fewer(1)
    var s = shape(1)
}

fn main() -> i32 {
    var x: i32 = 5
    var b      = bytes(&x)
    var p      = points(&x)
    var l      = fewer(&x)
    var s      = shape(&x)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s
// RUN: test ! -e %t.exe
// CHECK:      :40:18: error [SC028E]: field 'a' of 'B<*i32>' is a '[i8; 2]', and the braces give it a '[i32; 2]'
// CHECK-NEXT: :16:19: note [I900N]: the braces are written here
// CHECK-NEXT: :7:20: note [I900N]: 'a' is declared here
// CHECK:      :41:18: error [SC028E]: field 'a' of 'F<*i32>' is a '[i32; 2]', and the braces give it a '[f32; 2]'
// CHECK-NEXT: :20:19: note [I900N]: the braces are written here
// CHECK:      :42:18: error [SC028E]: field 'a' of 'L<*i32>' is a '[f64; 3]', and the braces give it a '[f32; 2]'
// CHECK-NEXT: :24:19: note [I900N]: the braces are written here
// CHECK:      :43:18: error [SC028E]: field 'a' of 'S<*i32>' is a '{{\[\[}}f64; 1]; 2]', and the braces give it a '[f32; 2]'
// CHECK-NEXT: :28:19: note [I900N]: the braces are written here
// CHECK-NOT:  error
