// A plain enum prints its variant's name after the enum's own, wherever it
// is printed: alone, through a function with an inferred type, as a struct's
// field, from another module, nested in a class, with values of its own, and
// from a nullable. A cast prints the number, and so do the specs that only a
// number has.

import inputs::enum_name_lib::*
import std::io::println

enum Color {
    Red,
    Green,
    Blue,
}

// Not dense, not ordered, negative.
enum Code derives i16 {
    Lost = -3,
    Ok   = 200,
    Gone = 41,
}

enum Wide derives u64 {
    Zero = 0,
    Top  = 18446744073709551615,
}

// One variant: a type with no storage.
enum One {
    Only,
}

class Door {
    pub enum Mode {
        Open,
        Shut,
    }

    pub var mode: Self::Mode = Self::Mode::Shut
}

struct Px {
    var c: Color
    var n: i32
}

struct Slot {
    var c: Color?
}

fn <T> show(const x: T) -> string {
    return f"{x}"
}

fn maybe(c: Color?) -> string {
    if c == null {
        return "none"
    }

    return f"{c}"
}

fn turn(c: *Color) -> i32 {
    *c = Color::Blue
    return 1
}

fn main() -> i32 {
    var c = Color::Green
    println(f"{c} {Color::Blue} {show(c)} {show(Color::Red)}")
    println(f"{Code::Lost} {Code::Ok} {show(Code::Gone)}")
    println(f"{Wide::Zero} {Wide::Top} {show(Wide::Top)}")
    println(f"{One::Only} {show(One::Only)}")
    println(f"{Level::High} {show(Level::Low)}")
    var d = Door()
    println(f"{d.mode} {show(d.mode)}")
    println(f"{Px { c: Color::Blue, n: 2 }} {show(Px { c: Color::Red, n: 3 })}")
    println(f"{maybe(Color::Red)} {maybe(null)}")
    println(f"{Slot { c: Color::Green }} {Slot { c: null }}")

    var t = (Color::Blue, 7)
    println(f"{t.0} {t.1}")

    println(f"{c as i32} {Code::Lost as i16} {Wide::Top as u64}")
    println(f"[{c:14}] [{c:<14}] [{c:>14}] [{c:^14}] [{c:*^14}] {c:?}")
    println(
        f"{Color::Blue:x} {Color::Blue:#x} {Color::Blue:b} {Color::Blue:o} {Color::Blue:03} {Color::Blue:+}",
    )

    // The hole holds the value it had at its turn.
    println(f"{c} {turn(&c)} {c}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines --strict-whitespace
//      CHECK:Color::Green Color::Blue Color::Green Color::Red
// CHECK-NEXT:Code::Lost Code::Ok Code::Gone
// CHECK-NEXT:Wide::Zero Wide::Top Wide::Top
// CHECK-NEXT:One::Only One::Only
// CHECK-NEXT:Level::High Level::Low
// CHECK-NEXT:Mode::Shut Mode::Shut
// CHECK-NEXT:Px { c: Color::Blue, n: 2 } Px { c: Color::Red, n: 3 }
// CHECK-NEXT:Color::Red none
// CHECK-NEXT:Slot { c: Color::Green } Slot { c: null }
// CHECK-NEXT:Color::Blue 7
// CHECK-NEXT:1 -3 18446744073709551615
// CHECK-NEXT:[Color::Green  ] [Color::Green  ] [  Color::Green] [ Color::Green ] [*Color::Green*] Color::Green
// CHECK-NEXT:2 0x2 10 2 002 +2
// CHECK-NEXT:Color::Green 1 Color::Blue
