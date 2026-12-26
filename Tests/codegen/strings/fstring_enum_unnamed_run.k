// A value of an open enum that has no variant prints its number after the
// enum's name, signed as the enum's integer is; a value that has one prints
// the variant's name. An enum
// imported from C++ prints its number.

ffi "c++" import "inputs/enum_unnamed.hh"

import std::io::println

@open enum Sig derives i8 {
    Hup = 1,
    Int = 2,
}

@open enum Big derives u64 {
    One = 1,
}

struct Holder {
    var s: Sig
}

fn <T> show(const x: T) -> string {
    return f"{x}"
}

fn main() -> i32 {
    println(f"{2 as Sig} {15 as Sig} {-4 as Sig} {show(15 as Sig)}")
    println(
        f"{18446744073709551600 as Big} {show(18446744073709551600 as Big)}",
    )

    println(f"{Holder { s: 9 as Sig }} [{9 as Sig:>8}]")
    println(f"{enum_unnamed::Two} {show(enum_unnamed::Two)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      Sig::Int Sig(15) Sig(-4) Sig(15)
// CHECK-NEXT: Big(18446744073709551600) Big(18446744073709551600)
// CHECK-NEXT: Holder { s: Sig(9) } [  Sig(9)]
// CHECK-NEXT: 2 2
