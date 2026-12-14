// A closed plain enum stored in a byte crosses a C boundary like any enum
// does in C++ `extern "C"`: an `@export` function and an `ffi "c"` function
// both take and return it, and C sees its underlying integer. The emitted
// header spells the enum over that integer.

pub enum Color { Red, Green, Blue }

@export("cabi_shade")
pub fn shade(c: Color) -> u32 {
    return (c as u32) * 10
}

pub ffi "c" fn cabi_pick(c: Color) -> Color {
    return if (c == Color::Red) => Color::Blue else => Color::Red
}

ffi "c" fn cabi_shade(c: Color) -> u32

fn main() -> i32 {
    return (cabi_shade(Color::Green) as i32) + (cabi_pick(Color::Red) as i32)
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 12
// RUN: rm -rf %t.h
// RUN: %kairo %s --type-check-only --emit-headers %t.h
// RUN: %FileCheck %s --check-prefix=HDR < %t.h/plain_width_c_abi.hh
// HDR: enum class Color : unsigned char {
// HDR: unsigned int shade(::plain_width_c_abi::Color c)
// HDR: extern "C"::plain_width_c_abi::Color cabi_pick(::plain_width_c_abi::Color c);
