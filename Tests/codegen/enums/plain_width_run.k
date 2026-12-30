// A plain enum without `derives` is stored in the narrowest unsigned word
// that holds its values when it is closed (enums-plain.mdx): `Color` is one
// byte, a closed enum with a value past 255 two. An `@open` one keeps u32,
// since `as` may give it any u32; `derives` keeps the type it names; a
// closed one with a single variant holds no byte. A record holding one packs around it,
// a nullable of a closed one is still one byte, and `as` reads and writes
// the value through the narrow word. An ADT with a `Color` payload uses
// the values past it for its other variant, so `Shape` is one byte too.
//
// The word is picked before any cast to the enum is typed, so a function
// written above an enum with discriminants (`early`) sees it too, and an
// enum nested in a struct is picked the same way.

import std::io::println

fn early() -> u16 = Flags::Big as u16
fn nested() -> u8 = Holder::Kind::Y as u8

enum Color { Red, Green, Blue }
@open enum Sig { Hup, Int }
enum Typed derives u16 { A, B }
enum Flags { Read = 1, Write = 2, RW = (Read | Write), Big = 300 }
enum Wide { A = 70000, B }
enum One { Only }
enum Many {
    V0, V1, V2, V3, V4, V5, V6, V7, V8, V9, V10, V11, V12, V13, V14, V15,
}

struct Holder {
    enum Kind { X = 3, Y = 9 }
    var k:   Self::Kind
    var tag: u8
}

struct Pair {
    var c: Color
    var b: u8
}

enum Shape { Dot { c: Color }, Empty }

fn color_of(v: u8) -> Color = v as Color

fn main() -> i32 {
    println(f"size {sizeof(Color)} {sizeof(Sig)} {sizeof(Typed)} {sizeof(Flags)} {sizeof(Wide)} {sizeof(One)} {sizeof(Many)}")
    println(f"align {alignof(Color)} {alignof(Flags)} {alignof(Sig)}")
    println(f"record {sizeof(Pair)} {sizeof(Holder)} {sizeof(Color?)} {sizeof(Shape)}")
    var c = Color::Blue
    println(f"cast {c as u8} {color_of(1) as u8} {early()} {nested()} {Wide::B as u32}")
    var n = 0
    for var i: u8 = 0; i < 3; ++i {
        match color_of(i) {
            case .Red   { n += 1 }
            case .Green { n += 10 }
            case .Blue  { n += 100 }
        }
    }

    println(f"match {n} {c}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      size 1 4 2 2 4 0 1
// CHECK-NEXT: align 1 2 4
// CHECK-NEXT: record 2 2 1 1
// CHECK-NEXT: cast 2 1 300 9 70001
// CHECK-NEXT: match 111 Color::Blue
