// A sum, a difference and a product in braces of a generic body, of a number known only
// at run time and a choice between literals, at the end of the range of an i32. The
// wider field of the specialization has the number an i64 or an f64 comes to, as in
// braces on the concrete type: 2147483647 + 2 is 2147483649.

import std::io::println

struct AloneWhole { var k: i64 }
struct <T> Whole { var v: T; var k: i32 }
struct <T> Whole<*T> { var v: *T; var k: i64 }
struct AlonePart { var k: f64 }
struct <T> Part { var v: T; var k: i32 }
struct <T> Part<*T> { var v: *T; var k: f64 }

fn sum_alone(n: i32, b: bool) -> AloneWhole {
    return AloneWhole { k: n + (if b => 2 else => 3) }
}

fn <T> sum(t: T, n: i32, b: bool) -> Whole<T> {
    return Whole<T> { v: t, k: n + (if b => 2 else => 3) }
}

fn less_alone(n: i32, b: bool) -> AloneWhole {
    return AloneWhole { k: (if b => -2 else => -3) - n }
}

fn <T> less(t: T, n: i32, b: bool) -> Whole<T> {
    return Whole<T> { v: t, k: (if b => -2 else => -3) - n }
}

fn product_alone(n: i32, b: bool) -> AloneWhole {
    return AloneWhole { k: n * (if b => 2 else => 3) }
}

fn <T> product(t: T, n: i32, b: bool) -> Whole<T> {
    return Whole<T> { v: t, k: n * (if b => 2 else => 3) }
}

fn arm_alone(n: i32, b: bool) -> AloneWhole {
    return AloneWhole { k: 1 + (if b => n else => 3) }
}

fn <T> arm(t: T, n: i32, b: bool) -> Whole<T> {
    return Whole<T> { v: t, k: 1 + (if b => n else => 3) }
}

fn real_alone(n: i32, b: bool) -> AlonePart {
    return AlonePart { k: n + (if b => 2 else => 3) }
}

fn <T> real(t: T, n: i32, b: bool) -> Part<T> {
    return Part<T> { v: t, k: n + (if b => 2 else => 3) }
}

fn main() -> i32 {
    var y: i32 = 3
    println(
        f"sum {sum_alone(2147483647, true).k} {sum(&y, 2147483647, true).k}",
    )

    println(
        f"sum {sum_alone(2147483647, false).k} {sum(&y, 2147483647, false).k}",
    )

    println(
        f"less {less_alone(2147483647, true).k} {less(&y, 2147483647, true).k}",
    )

    println(
        f"less {less_alone(2147483647, false).k} {less(&y, 2147483647, false).k}",
    )

    println(
        f"product {product_alone(2147483647, true).k} {product(&y, 2147483647, true).k}",
    )

    println(
        f"product {product_alone(2147483647, false).k} {product(&y, 2147483647, false).k}",
    )

    println(
        f"arm {arm_alone(2147483647, true).k} {arm(&y, 2147483647, true).k}",
    )

    println(
        f"arm {arm_alone(2147483647, false).k} {arm(&y, 2147483647, false).k}",
    )

    println(
        f"real {real_alone(2147483647, true).k} {real(&y, 2147483647, true).k}",
    )

    println(
        f"real {real_alone(2147483647, false).k} {real(&y, 2147483647, false).k}",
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
// OUT:      sum 2147483649 2147483649
// OUT-NEXT: sum 2147483650 2147483650
// OUT-NEXT: less -2147483649 -2147483649
// OUT-NEXT: less -2147483650 -2147483650
// OUT-NEXT: product 4294967294 4294967294
// OUT-NEXT: product 6442450941 6442450941
// OUT-NEXT: arm 2147483648 2147483648
// OUT-NEXT: arm 4 4
// OUT-NEXT: real 2147483649 2147483649
// OUT-NEXT: real 2147483650 2147483650
