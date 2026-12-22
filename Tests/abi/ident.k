// Numbers, disambiguators and identifiers of a symbol, and the names that are
// refused.

import ABI::Ident::{
    base62,
    disambiguator,
    identifier,
}
import std

fn show(const name: string) {
    var text? = identifier(name)
    if text == null {
        std::println("refused")
    } else {
        std::println(text)
    }
}

fn bytes(const b: [u8]) {
    show(string::from_bytes_unchecked(unwrap!(b.c_ptr()), b.size()))
}

fn main() -> i32 {
    // CHECK: _ 0_ Y_ Z_ 10_ 4GFfc2_ lYGhA16ahye_
    std::println(
        f"{base62(0)} {base62(1)} {base62(61)} {base62(62)} {base62(63)} {base62(4294967295)} {base62(u64::MAX)}",
    )

    // CHECK-NEXT: [] s_ s0_ sZ_
    std::println(
        f"[{disambiguator(0)}] {disambiguator(1)} {disambiguator(2)} {disambiguator(63)}",
    )

    // CHECK-NEXT: 5_4over
    show("4over")
    // CHECK-NEXT: u3_9ca
    show("é")
    // CHECK-NEXT: u5__0_ma
    show("$_0")
    // CHECK-NEXT: u9gre_6ka8i
    show("größe")
    // CHECK-NEXT: u6it2_ca
    show("it#2")
    // CHECK-NEXT: u10foobar_yca
    show("foo-bar")
    // CHECK-NEXT: 7foo_bar
    show("foo_bar")
    // CHECK-NEXT: u14Z3runvE3_0_rba
    show("Z3runvE3$_0")
    // CHECK-NEXT: {{^}}0{{$}}
    show("")

    // control characters, U+007F and the C1 range
    // CHECK-NEXT: refused
    bytes([0x61, 0x00])
    // CHECK-NEXT: refused
    bytes([0x0A])
    // CHECK-NEXT: refused
    bytes([0x1F])
    // CHECK-NEXT: refused
    bytes([0x7F])
    // CHECK-NEXT: refused
    bytes([0xC2, 0x80])
    // CHECK-NEXT: refused
    bytes([0xC2, 0x9F])
    // not UTF-8: a lone continuation, bytes that never occur, a cut sequence,
    // a bad continuation, overlong forms, a surrogate, past U+10FFFF
    // CHECK-NEXT: refused
    bytes([0x80])
    // CHECK-NEXT: refused
    bytes([0xFF])
    // CHECK-NEXT: refused
    bytes([0xF5, 0x80, 0x80, 0x80])
    // CHECK-NEXT: refused
    bytes([0x61, 0xC3])
    // CHECK-NEXT: refused
    bytes([0xE2, 0x82])
    // CHECK-NEXT: refused
    bytes([0xC3, 0x41])
    // CHECK-NEXT: refused
    bytes([0xC0, 0xAF])
    // CHECK-NEXT: refused
    bytes([0xE0, 0x80, 0xAF])
    // CHECK-NEXT: refused
    bytes([0xF0, 0x80, 0x80, 0xAF])
    // CHECK-NEXT: refused
    bytes([0xED, 0xA0, 0x80])
    // CHECK-NEXT: refused
    bytes([0xF4, 0x90, 0x80, 0x80])
    // U+00A0 is the first code point past the refused range
    // CHECK-NEXT: u2_6a
    bytes([0xC2, 0xA0])
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S/../../Compiler -o %t.exe
// RUN: %t.exe | %FileCheck %s
