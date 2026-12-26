// A call of a generic function in braces of a generic body, where the function has no
// instance for the type a specialization gives the field: a `compile_error!` in it, or in
// one that it calls, or a bound the type does not meet. A program that uses only the
// first declaration is right, with the type argument inferred or written.

import std::io::println

interface Add {
    fn op + (const self, const o: Self) -> Self
}

interface Tag {
    static fn tag() -> i32
}

extend i32 impl Tag {
    static fn tag() -> i32 {
        return 32
    }
}

/// No instance for a type of eight bytes.
fn <T impl Add> narrow(t: T) -> T {
    eval if sizeof T == 8 {
        compile_error!("four bytes at the most")
    }

    return t + t
}

fn <T impl Tag> tagged(t: T) -> T {
    return t
}

/// `narrow`, one call further in.
fn <T impl Add> through(t: T) -> T {
    return narrow(t) + t
}

struct <T> Whole { var v: T; var k: i32 }
struct <T> Whole<*T> { var v: *T; var k: i64 }
struct <T> Part { var v: T; var k: i32 }
struct <T> Part<*T> { var v: *T; var k: f64 }

fn <T> gated(t: T) -> Whole<T> {
    return Whole<T> { v: t, k: 1 + narrow(4) }
}

fn <T> gated_written(t: T) -> Whole<T> {
    return Whole<T> { v: t, k: narrow<i32>(4) }
}

fn <T> bound(t: T) -> Part<T> {
    return Part<T> { v: t, k: 1 + tagged(4) }
}

fn <T> bound_written(t: T) -> Part<T> {
    return Part<T> { v: t, k: tagged<i32>(4) }
}

fn <T> deep(t: T, b: bool) -> Whole<T> {
    return Whole<T> { v: t, k: if b => through(4) else => 1 }
}

fn main() -> i32 {
    println(f"gated {gated(1).k} {gated_written(1).k} {gated<bool>(true).k}")
    println(f"bound {bound(1).k} {bound_written(1).k} {bound<bool>(true).k}")
    println(
        f"deep {deep(1, true).k} {deep(1, false).k} {deep<bool>(true, true).k}",
    )

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
// OUT:      gated 9 8 9
// OUT-NEXT: bound 5 4 5
// OUT-NEXT: deep 12 1 12
