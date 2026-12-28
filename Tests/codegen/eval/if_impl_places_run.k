// `T impl I` gives the answer a bound gives wherever a generic asks it: an
// `else if` of an `eval if` expression, a field initializer, a default
// argument, a closure, and an expression with no `eval`. The columns are: fits,
// no word on the member, and no word on a class that declares the `impl`.

import std

interface Shape {
    fn area(const self) -> i32
}

class Fits {
    pub fn Fits(self) { }
    pub fn area(const self) -> i32 {
        return 7
    }
}

class Plain {
    pub fn Plain(self) { }
    fn area(const self) -> i32 {
        return 7
    }
}

class Own impl Shape {
    pub fn Own(self) { }
    fn area(const self) -> i32 {
        return 7
    }
}

fn <T> chained() -> i32 {
    return eval if __builtin_size_of<T>() == 77 => 1 else if T impl Shape => 2 else => 3
}

class <T> Field {
    pub var fits: bool = eval if T impl Shape => true else => false
    pub fn Field(self) { }
}

fn <T> preset(const x: T, fits: bool = eval if T impl Shape => true else => false) -> bool {
    return fits
}

fn <T> closed() -> bool {
    var ask = fn () -> bool {
        return eval if T impl Shape => true else => false
    }

    return ask()
}

fn <T> closed_statement() -> bool {
    var ask = fn () -> bool {
        eval if T impl Shape {
            return true
        }

        return false
    }

    return ask()
}

fn <T> value() -> bool {
    return T impl Shape
}

fn <T> branch() -> bool {
    if T impl Shape {
        return true
    }

    return false
}

fn main() -> i32 {
    std::println(
        f"chained {chained<Fits>()} {chained<Plain>()} {chained<Own>()}",
    )

    std::println(
        f"field {Field<Fits>().fits} {Field<Plain>().fits} {Field<Own>().fits}",
    )

    std::println(f"preset {preset(Fits())} {preset(Plain())} {preset(Own())}")
    std::println(f"closed {closed<Fits>()} {closed<Plain>()} {closed<Own>()}")
    std::println(
        f"closed statement {closed_statement<Fits>()} {closed_statement<Plain>()} {closed_statement<Own>()}",
    )

    std::println(f"value {value<Fits>()} {value<Plain>()} {value<Own>()}")
    std::println(f"branch {branch<Fits>()} {branch<Plain>()} {branch<Own>()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: chained 2 3 2
// CHECK-NEXT: field true false true
// CHECK-NEXT: preset true false true
// CHECK-NEXT: closed true false true
// CHECK-NEXT: closed statement true false true
// CHECK-NEXT: value true false true
// CHECK-NEXT: branch true false true
