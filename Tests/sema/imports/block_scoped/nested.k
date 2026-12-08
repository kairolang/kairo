// A nested block's import of the same name shadows the enclosing block's
// until the nested block closes.

import std::io

fn main() -> i32 {
    import self::lib::math as m
    var a = m::twice(1)
    {
        import self::lib::other as m
        a += m::twice(1)
    }
    a += m::twice(1)
    io::println(f"{a}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 105
