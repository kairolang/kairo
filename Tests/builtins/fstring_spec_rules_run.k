// What a format spec prints, one line per rule: the order of its parts, a negative integer in a base (sign, then
// magnitude), '#X' (the prefix in upper case too), '^' with an odd fill count (the extra one goes on the right), a
// precision with no type (significant digits, characters on a string), '{x=}', and the text of a type's repr() or
// op as, which is padded and quoted as a string is.

import std::io::println

class Shown {
    pub fn repr(const self) -> string {
        return "R!"
    }
}

class Converted {
    pub fn op as(const self) -> string {
        return "as-C"
    }
}

fn main() -> i32 {
    var n: i32 = -42
    var v: f64 = 3.5

    // CHECK: form [***+3.500e+00] [***-0x2a] [***+0b101] [-0x000002a]
    println(f"form [{v:*>+13.3e}] [{n:*>#8x}] [{5:*>+#9b}] [{n:#010x}]")
    // CHECK-NEXT: base [-0x2a] [-0x0002a] [-2a] [-2A] [-0o52] [-0b101010] [-0X2A]
    println(
        f"base [{n:#x}] [{n:#08x}] [{n:x}] [{n:X}] [{n:#o}] [{n:#b}] [{n:#X}]",
    )

    // CHECK-NEXT: upper [0XFF] [FF] [0xff]
    println(f"upper [{255:#X}] [{255:X}] [{255:#x}]")
    // CHECK-NEXT: center [ x  ] [*x**] [ 7  ]
    println(f"center [{'x':^4}] [{'x':*^4}] [{7:^4}]")
    // CHECK-NEXT: precision [1.23e+06] [hel] [3] [4] [1e+02]
    println(
        f"precision [{1234567.891:.3}] [{"hello":.3}] [{3.0}] [{v:.0}] [{100.0:.1}]",
    )

    // CHECK-NEXT: debug n=-42 n=   -42 v=3.5
    println(f"debug {n=} {n=:>6} {v=}")
    // CHECK-NEXT: repr [      R!] ["R!"] [    as-C] [R!] [as-C]
    println(
        f"repr [{Shown{}:>8}] [{Shown{}:?}] [{Converted{}:>8}] [{Shown{}}] [{Converted{}}]",
    )

    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --strict-whitespace
