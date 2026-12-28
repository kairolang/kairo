// A `static` local that starts with a constant is the program's from the
// start: no call gives it its value, so a function that promised `const` or
// `@pure` may hold one. A call of an `eval fn` is such a constant whatever
// its arguments are made of, and so are what `eval` stands in front of and a
// field whose default reads the constant field beside it.

import std::io::println

eval WIDE: bool = true

eval fn twice(x: i32) -> i32 {
    return x * 2
}

struct Span {
    var from: i32 = 1
    var to:   i32 = 4
}

eval fn spread(s: Span) -> i32 {
    return s.to - s.from
}

@pure
@no_inline
fn chosen() -> i32 {
    static s: i32 = twice(if WIDE => 3 else => 4)
    return s
}

@pure
@no_inline
fn nested() -> i32 {
    static s: i32 = 1 + twice(twice(if WIDE => 3 else => 4))
    return s
}

@pure
@no_inline
fn of_a_record() -> i32 {
    static s: i32 = spread(Span { from: 2, to: 9 })
    return s
}

@pure
@no_inline
fn written() -> i32 {
    static s: i32 = eval twice(if WIDE => 5 else => 4)
    return s
}

struct Pair {
    var a: i32 = 1
    var b: i32 = a + 1
}

struct Holder {
    var p: Pair = Pair { a: 4 }
    var c: i32  = p.a * 2
}

@pure
@no_inline
fn beside() -> i32 {
    static t: Pair = Pair {}
    return t.b
}

@pure
@no_inline
fn beside_a_given_one() -> i32 {
    static t: Pair = Pair { a: 6 }
    return t.b
}

@pure
@no_inline
fn beside_a_record() -> i32 {
    static t: Holder
    return t.c + t.p.b
}

fn main() -> i32 {
    println(f"{chosen()} {nested()} {of_a_record()} {written()}")
    println(f"{chosen()} {nested()} {of_a_record()} {written()}")
    println(f"{beside()} {beside_a_given_one()} {beside_a_record()}")
    println(f"{beside()} {beside_a_given_one()} {beside_a_record()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 6 13 7 10
// CHECK-NEXT: 6 13 7 10
// CHECK-NEXT: 2 7 13
// CHECK-NEXT: 2 7 13
