// Braces of a generic body whose head is written without its arguments give the
// number of the type the field has in the instance, as with the arguments written.

import std::io::println

struct <T> Pick { var v: T; var k: i32 }
struct <T> Pick<*T> { var v: *T; var k: i64 }
struct <T> Row { var v: T; var k: [i32; 2] }
struct <T> Row<*T> { var v: *T; var k: [i64; 2] }
struct <T> Outer { var v: T; var g: Pick<T> }
struct <T> Ahead { var k: i32; var v: T }
struct <T> Ahead<*T> { var k: i64; var v: *T }

fn <T> same(t: T) -> T {
    return t
}

fn <T> call(t: T, n: i32) -> Pick<T> {
    return Pick { v: t, k: same(3) + (if n > 3 => 2147483647 else => 1) }
}

fn <T> list(t: T, n: i32) -> Row<T> {
    return Row { v: t, k: [same(3) + (if n > 3 => 2147483647 else => 1), 2] }
}

fn <T> nested(t: T, n: i32) -> Outer<T> {
    return Outer { v: t, g: Pick { v: t, k: same(3) + (if n > 3 => 2147483647 else => 1) } }
}

fn <T> ahead(t: T, n: i32) -> Ahead<T> {
    return Ahead { k: same(3) + (if n > 3 => 2147483647 else => 1), v: t }
}

fn <T> integer(t: T, n: i32) -> Pick<T> {
    return Pick { v: t, k: n + same(3) + (if n > 3 => 2147483647 else => 1) }
}

fn <T> sum(t: T, n: i32) -> Pick<T> {
    return Pick { v: t, k: 2147483647 + (if n > 3 => 3 else => -2147483643) }
}

fn main() -> i32 {
    var y: i32 = 3
    println(f"call {call(&y, 5).k} {call(y, 1).k}")
    println(f"list {list(&y, 5).k[0]} {list(y, 1).k[0]}")
    println(f"nested {nested(&y, 5).g.k} {nested(y, 1).g.k}")
    println(f"ahead {ahead(&y, 5).k} {ahead(y, 1).k}")
    println(f"integer {integer(&y, 5).k} {integer(y, 1).k}")
    println(f"sum {sum(&y, 5).k} {sum(y, 1).k}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
// OUT:      call 2147483650 4
// OUT-NEXT: list 2147483650 4
// OUT-NEXT: nested 2147483650 4
// OUT-NEXT: ahead 2147483650 4
// OUT-NEXT: integer 2147483655 5
// OUT-NEXT: sum 2147483650 4
