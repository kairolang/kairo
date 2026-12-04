// An integer literal at f80 / f128 is rounded once, ties to even. f80 holds
// 64 significand bits: 2^64 + 1 is a tie between 2^64 and 2^64 + 2 and goes
// to 2^64, 2^64 + 3 a tie between 2^64 + 2 and 2^64 + 4 and goes to 2^64 + 4.
// f128 holds 113: 2^113 + 1 goes to 2^113. 2^200 is wider than 128 bits
// and exact at both.

import std::io

fn main() -> i32 {
    var bad = 0

    var i: f80  = 18446744073709551617
    var j: f80  = 18446744073709551619
    var k: f128 = 10384593717069655257060992658440193
    if i != 0x1p64 || j != 0x1.0000000000000004p64 || k != 0x1p113 {
        io::println("f80 / f128")
        bad += 1
    }

    var l: f80  = -12345
    var m: f128 = 12345
    var n: f80  = 1606938044258990275541962092341162602522202993782792835301376
    var o: f128 = 1606938044258990275541962092341162602522202993782792835301376
    if l != -12345.0 || m != 12345.0 || n != 0x1p200 || o != 0x1p200 {
        io::println("exact")
        bad += 1
    }

    io::println(f"bad {bad}")
    return bad
}

// --- lit wiring ---
// REQUIRES: host-x86_64, host-linux
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe 2>&1 | %FileCheck %s --check-prefix=BUILD --allow-empty
// RUN: %t.exe | %FileCheck %s
// BUILD-NOT: warning
// CHECK: bad 0
