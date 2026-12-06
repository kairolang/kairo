import lib::*

fn first_two(n: i32) panic(IOError) -> i32 {
    var g = entries(n)
    var a? = g.next()
    var b? = g.next()
    return unwrap!(a) * 10 + unwrap!(b)
}

fn main() -> i32 {
    var h = open(2)
    var s: i32 = 0
    try { s = drain(move(h)) } catch { return 1 }
    if s != 1 { return 2 }
    try { s = drain(entries(9)) } catch e: IOError { s = e.code }
    if s != 3 { return 3 }
    var g = entries(5)
    s = 0
    try {
        for var k = 0; k < 9; ++k {
            var v? = g.next()
            s += unwrap!(v)
        }
    } catch e: IOError { s = s * 10 + e.code }
    if s != 33 { return 4 }
    if (try first_two(4) catch => -1) != 1 { return 5 }
    if (try first_two(3) catch e: IOError => 0) != 1 { return 6 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
