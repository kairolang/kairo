// XFAIL: *
// A call for a field that a specialization makes a `char` or a `byte` gives it the
// code the call has, as in braces on the concrete type. Such a value has no form for
// the type of the field in the instance.

import std::io::println

struct AloneChar { var k: char }
struct AloneByte { var k: byte }
struct <T> Letter { var v: T; var k: i32 }
struct <T> Letter<*T> { var v: *T; var k: char }
struct <T> Octet { var v: T; var k: i32 }
struct <T> Octet<*T> { var v: *T; var k: byte }

fn <T> same(t: T) -> T {
    return t
}

fn letter_alone() -> AloneChar {
    return AloneChar { k: same(65) }
}

fn octet_alone() -> AloneByte {
    return AloneByte { k: same(65) }
}

fn <T> letter(t: T) -> Letter<T> {
    return Letter<T> { v: t, k: same(65) }
}

fn <T> octet(t: T) -> Octet<T> {
    return Octet<T> { v: t, k: same(65) }
}

fn main() -> i32 {
    var y: i32 = 3
    println(f"{letter_alone().k as u32} {letter(&y).k as u32}")
    println(f"{octet_alone().k as u32} {octet(&y).k as u32}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
// OUT:      65 65
// OUT-NEXT: 65 65
