// A field's initializer that converts through an `@implicit op as` calls it each
// time the record is built, whichever file builds it: two calls of a function
// that builds one convert twice.

import self::inputs::default_conversion::*
import std::io::println

@no_inline
fn braces() -> i32 {
    return Braces {}.w
}

@no_inline
fn called() -> i32 {
    return Called {}.w
}

@no_inline
fn argument() -> i32 {
    return Argument {}.w
}

@no_inline
fn element() -> i32 {
    return Element {}.w
}

@no_inline
fn nested() -> i32 {
    return Nested {}.w
}

@no_inline
fn generic() -> i32 {
    return Generic<i32> {}.w
}

@no_inline
fn inherits() -> i32 {
    var made: Inherits
    return made.w
}

@no_inline
fn payload() -> i32 {
    return Payload {}.w
}

@no_inline
fn argument_default() -> i32 {
    return omitted()
}

@pure
@no_inline
fn kept() -> i32 {
    return Kept {}.w
}

fn main() -> i32 {
    braces()
    braces()
    println(f"braces {count()}")

    called()
    called()
    println(f"called {count()}")

    argument()
    argument()
    println(f"argument {count()}")

    element()
    element()
    println(f"element {count()}")

    nested()
    nested()
    println(f"nested {count()}")

    generic()
    generic()
    println(f"generic {count()}")

    inherits()
    inherits()
    println(f"inherits {count()}")

    payload()
    payload()
    println(f"payload {count()}")

    argument_default()
    argument_default()
    println(f"argument_default {count()}")

    println(f"kept {kept()} {count()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -finfer-purity -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -finfer-purity -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s
// CHECK:      braces 2
// CHECK-NEXT: called 4
// CHECK-NEXT: argument 6
// CHECK-NEXT: element 8
// CHECK-NEXT: nested 10
// CHECK-NEXT: generic 12
// CHECK-NEXT: inherits 14
// CHECK-NEXT: payload 16
// CHECK-NEXT: argument_default 18
// CHECK-NEXT: kept 1 18
