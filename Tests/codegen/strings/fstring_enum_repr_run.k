// An enum whose type has a text of its own, a `repr` or an `op as` to
// string, prints that text and not its variant's name: alone, through a
// function with an inferred type, and quoted as a struct's field.

import std::io::println

enum Color {
    Red,
    Green,
}

extend Color impl Repr {
    fn repr(const self) -> string {
        return if (self == Color::Red) => ("red") else => "green"
    }
}

enum Unit {
    Metre,
    Second,
}

extend Unit {
    pub fn op as (const self) -> string {
        return if (self == Unit::Metre) => ("m") else => "s"
    }
}

struct Holder {
    var c: Color
    var u: Unit
}

fn <T> show(const x: T) -> string {
    return f"{x}"
}

fn main() -> i32 {
    var c = Color::Green
    println(f"{c} {show(c)} [{c:>6}]")
    println(f"{Unit::Second} {show(Unit::Metre)}")
    println(f"{Holder { c: Color::Red, u: Unit::Second }}")
    println(f"{c:x}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      green green [ green]
// CHECK-NEXT: s m
// CHECK-NEXT: Holder { c: "red", u: "s" }
// CHECK-NEXT: 1
