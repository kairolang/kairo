// The specs of an enum's hole. A width, a fill, an alignment and a precision
// shape the variant's name as text; a base, `+`, `#` and `0` shape the
// number. Flags combined into a value print the variant that has it, else the
// number after the enum's name. The name is the enum's own, whatever module
// or class it is in, as a struct's is.

import std::io::println

enum Color {
    Red,
    Green = 5,
}

@open enum Flags derives u32 {
    Read  = 1,
    Write = 2,
    Both  = 3,
}

module paint {
    pub enum Tone {
        Dark,
        Light,
    }
}

class Outer {
    pub enum Color {
        Cyan,
        Pink,
    }

    pub var c: Self::Color = Self::Color::Pink
}

struct Pair {
    var c: Color
    var f: Flags
}

fn with(a: Flags, b: u32) -> Flags {
    return ((a as u32) | b) as Flags
}

fn show(c: Color?) -> string {
    if c == null {
        return "null"
    }

    return f"{c:.7}"
}

fn main() -> i32 {
    var g = Color::Green
    println(f"[{g:>14}] [{g:*^16}] [{g:.3}] [{g:_>6.3}] [{g:>3}]")
    println(f"{g:#x} {g:03} {g:+} {g:b}")
    println(
        f"{with(Flags::Read, 2)} {with(Flags::Read, 256)} [{with(Flags::Read, 256):*<12}] {with(Flags::Read, 256):x}",
    )

    println(f"{paint::Tone::Light} {Outer().c}")
    println(
        f"{Pair { c: g, f: Flags::Write }} {Pair { c: g, f: with(Flags::Write, 8) }}",
    )

    println(f"{show(g)} {show(null)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      [  Color::Green] [**Color::Green**] [Col] [___Col] [Color::Green]
// CHECK-NEXT: 0x5 005 +5 101
// CHECK-NEXT: Flags::Both Flags(257) [Flags(257)**] 101
// CHECK-NEXT: Tone::Light Color::Pink
// CHECK-NEXT: Pair { c: Color::Green, f: Flags::Write } Pair { c: Color::Green, f: Flags(10) }
// CHECK-NEXT: Color:: null
