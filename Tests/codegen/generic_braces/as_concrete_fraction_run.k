// An operator in braces of a generic body on an f32 known only at run time and a choice
// between fractions. The f64 field of the specialization has the f64 number, rounded
// once, as in braces on the concrete type: an f32 of 0.1 and 0.25 are
// 0.3500000014901161.

import std::io::println

struct AloneHalf { var k: f64 }
struct <T> Half { var v: T; var k: f32 }
struct <T> Half<*T> { var v: *T; var k: f64 }

fn sum_alone(r: f32, b: bool) -> AloneHalf {
    return AloneHalf { k: r + (if b => 0.25 else => 0.5) }
}

fn <T> sum(t: T, r: f32, b: bool) -> Half<T> {
    return Half<T> { v: t, k: r + (if b => 0.25 else => 0.5) }
}

fn arm_alone(r: f32, b: bool) -> AloneHalf {
    return AloneHalf { k: 1.0 + (if b => r else => 2.0) }
}

fn <T> arm(t: T, r: f32, b: bool) -> Half<T> {
    return Half<T> { v: t, k: 1.0 + (if b => r else => 2.0) }
}

fn product_alone(r: f32, b: bool) -> AloneHalf {
    return AloneHalf { k: -(r * (if b => 0.2 else => 0.3)) }
}

fn <T> product(t: T, r: f32, b: bool) -> Half<T> {
    return Half<T> { v: t, k: -(r * (if b => 0.2 else => 0.3)) }
}

fn main() -> i32 {
    var y: i32 = 3
    println(f"sum {sum_alone(0.1, true).k} {sum(&y, 0.1, true).k}")
    println(f"sum {sum_alone(0.1, false).k} {sum(&y, 0.1, false).k}")
    println(f"arm {arm_alone(0.1, true).k} {arm(&y, 0.1, true).k}")
    println(f"arm {arm_alone(0.1, false).k} {arm(&y, 0.1, false).k}")
    println(f"product {product_alone(0.1, true).k} {product(&y, 0.1, true).k}")
    println(
        f"product {product_alone(0.1, false).k} {product(&y, 0.1, false).k}",
    )

    return 0
}

// --- lit wiring -----------------------------------------------------------
// XFAIL: *
// Waits on braces of a generic body that work a number out in the type the field has
// in the instance, and not in the type of the first declaration's field.
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
// OUT:      sum 0.3500000014901161 0.3500000014901161
// OUT-NEXT: sum 0.6000000014901161 0.6000000014901161
// OUT-NEXT: arm 1.1000000014901161 1.1000000014901161
// OUT-NEXT: arm 3 3
// OUT-NEXT: product -0.020000000298023225 -0.020000000298023225
// OUT-NEXT: product -0.030000000447034835 -0.030000000447034835
