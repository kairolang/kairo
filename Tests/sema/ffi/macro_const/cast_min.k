// A macro whose cast lands on its type's minimum: the value is the negation
// of a magnitude its own type cannot hold (2^31 at int), so it has to reach
// the backend negated whole, in a form read at that type. Checked in an eval
// initializer, a local, a comparison and a negation, beside an unsigned wrap
// and macros with no cast.

ffi "c" import "cast_min.h"

import std::io::println

pub eval I: i32 = INT_LOW!
eval     S: i16 = SHORT_LOW!
eval     C: i8  = SCHAR_LOW!
eval     B: u8  = BYTE_WRAP!
eval     L: i64 = LL_LOW!
eval     P: i32 = PLAIN!

fn main() -> i32 {
    println(f"{I} {S} {C} {B} {L} {P}")
    var i: i32 = INT_LOW!
    var s: i16 = SHORT_LOW!
    var l: i64 = LONG_LOW!
    println(f"{i} {s} {l}")
    println(f"{INT_LOW!} {SHORT_LOW!} {SCHAR_LOW!} {BYTE_WRAP!} {LL_LOW!}")
    println(f"{-PLAIN!} {NEG_PLAIN!} {-NEG_PLAIN!}")
    if I < 0 && INT_LOW! < 0 && S < 0 {
        return 0
    }

    return 1
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: host-x86_64, host-linux
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe 2>&1 | %FileCheck %s --check-prefix=BUILD --allow-empty
// RUN: %t.exe | %FileCheck %s
// BUILD-NOT: {{warning|error}}
// CHECK: -2147483648 -32768 -128 255 -9223372036854775808 1234
// CHECK-NEXT: -2147483648 -32768 -9223372036854775808
// CHECK-NEXT: -2147483648 -32768 -128 255 -9223372036854775808
// CHECK-NEXT: -1234 -7 7
