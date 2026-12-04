// A float literal with no suffix and no expected float type is f64 when it
// fits f64, else the narrowest wider float the target has that holds it:
// f80 or f128 (the first one the target has that holds it) up to about
// 1.19e4932, f256 past that or on a target with neither. Its value is kept, not
// rounded to an f64 infinity.

import std::io

fn <T> id(x: T) -> T {
    return x
}

fn main() -> i32 {
    var bad = 0

    // fit f64: stay f64 (an f64 local takes them with no conversion)
    var a = 1.7976931348623157e308
    var b = 1.5
    var da: f64 = a
    var db: f64 = b
    if da != f64::MAX || db != 1.5 {
        io::println("f64 fit")
        bad += 1
    }

    // past f64: f80 or f128, finite
    var c = 1e400
    var d = 0x1p2000
    var e = -1e400
    io::println(f"{c} {e}")
    if !(c > 1e399 && c < 1e401) || e != -c || !(d > 1e600 && d < 1e603) {
        io::println("past f64")
        bad += 1
    }

    // past f128: f256
    var f = 1e5000
    var g: f256 = f
    io::println(f"{g}")

    // a generic T deduced from one is that wider float
    var h = id(1e400)
    io::println(f"{h}")

    io::println(f"bad {bad}")
    return bad
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 1e+400 -1e+400
// CHECK-NEXT: 1e+5000
// CHECK-NEXT: 1e+400
// CHECK-NEXT: bad 0
