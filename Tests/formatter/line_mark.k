// RUN: %kfmt --stdout %s | diff -u %s -
// RUN: %kfmt --check %s
//
// `@line` and `@file` stay on their own lines, where they stand: before an
// import, a declaration, a member and a statement, and last in a body.

@file("gen/head.in")
import std::io::println

@file("gen/shape.in")
@line(10)
struct Shape {
    var w: i32

    @line(20)
    var h: i32
}

/// A documented function.
@line(30)
fn area(s: Shape) -> i32 {
    @line(40) // the body
    var a = s.w * s.h

    @line(50)
    return a
    @file("gen/tail.in")
}

@line(60)
