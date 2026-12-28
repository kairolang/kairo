// An operator in braces of a generic body with an operand known only at run time is
// worked out in the type of the specialization's field, as in braces on the concrete
// type: a sum past the first declaration's type does not wrap in a wider one, and a
// shift counts to its width. A row is the value from braces on the concrete type, then
// from the same braces in the generic body.

import std::io::println

fn twice(n: i32) -> i32 {
    return n + n
}

struct AloneWhole { var k: i64 }
struct <T> Whole { var v: T; var k: i32 }
struct <T> Whole<*T> { var v: *T; var k: i64 }
struct AloneLarge { var k: i128 }
struct <T> Large { var v: T; var k: i64 }
struct <T> Large<*T> { var v: *T; var k: i128 }
struct AlonePart { var k: f64 }
struct <T> Part { var v: T; var k: i32 }
struct <T> Part<*T> { var v: *T; var k: f64 }
struct AloneFree { var k: i64 }
struct <T> Free { var v: T; var k: u32 }
struct <T> Free<*T> { var v: *T; var k: i64 }

fn sum_alone(n: i32, b: bool) -> AloneWhole {
    return AloneWhole { k: n + (if b => 2 else => 3) }
}

fn <T> sum(t: T, n: i32, b: bool) -> Whole<T> {
    return Whole<T> { v: t, k: n + (if b => 2 else => 3) }
}

fn arm_alone(n: i32, b: bool) -> AloneWhole {
    return AloneWhole { k: 1 + (if b => n else => 2) }
}

fn <T> arm(t: T, n: i32, b: bool) -> Whole<T> {
    return Whole<T> { v: t, k: 1 + (if b => n else => 2) }
}

fn called_alone(n: i32, b: bool) -> AloneWhole {
    return AloneWhole { k: twice(n) - (if b => 1 else => 2) }
}

fn <T> called(t: T, n: i32, b: bool) -> Whole<T> {
    return Whole<T> { v: t, k: twice(n) - (if b => 1 else => 2) }
}

fn product_alone(n: i32) -> AloneWhole {
    return AloneWhole { k: n * (match n { case 5 => 2 default => 3 }) }
}

fn <T> product(t: T, n: i32) -> Whole<T> {
    return Whole<T> { v: t, k: n * (match n { case 5 => 2 default => 3 }) }
}

fn negated_alone(n: i32, b: bool) -> AloneWhole {
    return AloneWhole { k: -(if b => n else => 2) }
}

fn <T> negated(t: T, n: i32, b: bool) -> Whole<T> {
    return Whole<T> { v: t, k: -(if b => n else => 2) }
}

fn shifted_alone(n: i32) -> AloneWhole {
    return AloneWhole { k: 1 << n }
}

fn <T> shifted(t: T, n: i32) -> Whole<T> {
    return Whole<T> { v: t, k: 1 << n }
}

fn right_alone(n: i32) -> AloneWhole {
    return AloneWhole { k: -64 >> n }
}

fn <T> right(t: T, n: i32) -> Whole<T> {
    return Whole<T> { v: t, k: -64 >> n }
}

fn large_alone(n: i32) -> AloneLarge {
    return AloneLarge { k: 1 << n }
}

fn <T> large(t: T, n: i32) -> Large<T> {
    return Large<T> { v: t, k: 1 << n }
}

fn part_alone(n: i32, b: bool) -> AlonePart {
    return AlonePart { k: n + (if b => 2 else => 3) }
}

fn <T> part(t: T, n: i32, b: bool) -> Part<T> {
    return Part<T> { v: t, k: n + (if b => 2 else => 3) }
}

fn free_alone(n: u32, b: bool) -> AloneFree {
    return AloneFree { k: n - (if b => 2 else => 3) }
}

fn <T> free(t: T, n: u32, b: bool) -> Free<T> {
    return Free<T> { v: t, k: n - (if b => 2 else => 3) }
}

fn summed_alone(n: i32, b: bool) -> AlonePart {
    return AlonePart { k: (n + 2) / (if b => 2 else => 3) }
}

fn <T> summed(t: T, n: i32, b: bool) -> Part<T> {
    return Part<T> { v: t, k: (n + 2) / (if b => 2 else => 3) }
}

fn above_alone(n: i32, b: bool) -> AloneWhole {
    return AloneWhole { k: n + (2000000000 + (if b => 2000000000 else => 1)) }
}

fn <T> above(t: T, n: i32, b: bool) -> Whole<T> {
    return Whole<T> { v: t, k: n + (2000000000 + (if b => 2000000000 else => 1)) }
}

fn main() -> i32 {
    var y: i32 = 3
    println(
        f"sum {sum_alone(2147483647, true).k} {sum(&y, 2147483647, true).k}",
    )

    println(f"sum {sum_alone(5, false).k} {sum(&y, 5, false).k}")
    println(
        f"arm {arm_alone(2147483647, true).k} {arm(&y, 2147483647, true).k}",
    )

    println(f"arm {arm_alone(5, false).k} {arm(&y, 5, false).k}")
    println(
        f"called {called_alone(-1073741824, true).k} {called(&y, -1073741824, true).k}",
    )

    println(f"called {called_alone(5, false).k} {called(&y, 5, false).k}")
    println(f"product {product_alone(5).k} {product(&y, 5).k}")
    println(
        f"product {product_alone(2147483647).k} {product(&y, 2147483647).k}",
    )

    println(
        f"negated {negated_alone(-2147483648, true).k} {negated(&y, -2147483648, true).k}",
    )

    println(f"negated {negated_alone(5, false).k} {negated(&y, 5, false).k}")
    println(f"shifted {shifted_alone(5).k} {shifted(&y, 5).k}")
    println(f"shifted {shifted_alone(40).k} {shifted(&y, 40).k}")
    println(f"right {right_alone(2).k} {right(&y, 2).k}")
    println(f"right {right_alone(33).k} {right(&y, 33).k}")
    println(f"large {large_alone(5).k} {large(&y, 5).k}")
    println(f"large {large_alone(100).k} {large(&y, 100).k}")
    println(
        f"part {part_alone(2147483647, true).k} {part(&y, 2147483647, true).k}",
    )

    println(f"part {part_alone(5, false).k} {part(&y, 5, false).k}")
    println(f"free {free_alone(1, true).k} {free(&y, 1, true).k}")
    println(f"free {free_alone(5, false).k} {free(&y, 5, false).k}")
    println(f"summed {summed_alone(5, true).k} {summed(&y, 5, true).k}")
    println(f"summed {summed_alone(2, false).k} {summed(&y, 2, false).k}")
    println(f"above {above_alone(5, true).k} {above(&y, 5, true).k}")
    println(f"above {above_alone(5, false).k} {above(&y, 5, false).k}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
// OUT:      sum 2147483649 2147483649
// OUT-NEXT: sum 8 8
// OUT-NEXT: arm 2147483648 2147483648
// OUT-NEXT: arm 3 3
// OUT-NEXT: called -2147483649 -2147483649
// OUT-NEXT: called 8 8
// OUT-NEXT: product 10 10
// OUT-NEXT: product 6442450941 6442450941
// OUT-NEXT: negated 2147483648 2147483648
// OUT-NEXT: negated -2 -2
// OUT-NEXT: shifted 32 32
// OUT-NEXT: shifted 1099511627776 1099511627776
// OUT-NEXT: right -16 -16
// OUT-NEXT: right -1 -1
// OUT-NEXT: large 32 32
// OUT-NEXT: large 1267650600228229401496703205376 1267650600228229401496703205376
// OUT-NEXT: part 2147483649 2147483649
// OUT-NEXT: part 8 8
// OUT-NEXT: free -1 -1
// OUT-NEXT: free 2 2
// OUT-NEXT: summed 3.5 3.5
// OUT-NEXT: summed 1.3333333333333333 1.3333333333333333
// OUT-NEXT: above 4000000005 4000000005
// OUT-NEXT: above 2000000006 2000000006
